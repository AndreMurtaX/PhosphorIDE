unit uaiprotocol;

{ OPENAI AND GOOGLE, EACH IN ITS OWN PROTOCOL.

  The conversation is kept in one format, the one of Anthropic, whatever the service is: the
  tools, the record on disk and the change of a model in the middle know no other. This unit
  is the two translators, one in each direction, and nothing outside of it knows a word of
  the other two protocols.

  - OpenAI: the Responses API, with `store` false: OpenAI keeps no conversation, and what the
    model thought comes back to us in a cipher that only it reads.
  - Google: generateContent, which keeps nothing between two requests. Google calls the
    Interactions API the one for new work and says that this one stays; the shape of the
    body below was checked against the true service on 2026-12-30, which reads it before it
    looks at the key.

  WHAT IS OF ONE SERVICE STANDS IN A BLOCK OF ITS OWN, just before the words or the call that
  it belongs to: openai_thought, openai_phase, google_signature, google_space. So ForgetThoughts, which
  leaves only the blocks that every service has, takes it out when the model changes, and a
  text or a call never has a member that another service would refuse.

  Read in developers.openai.com/api and aistudio.google.com/docs on 2026-12-30. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, uaiservices, uaiclient;

type
  { Only what is whole is read: an item when it is done, and the answer when it ends. }
  TOpenAiReader = class(TEventReader)
  private
    FRefused: Boolean;
    procedure TakeItem(AItem: TJSONObject);
    procedure Failed(const ACode, AWords: String);
  protected
    procedure TakeEvent(O: TJSONObject); override;
  end;

  TGoogleReader = class(TEventReader)
  private
    FText: String;             // it comes in pieces
    FSaid: String;             // the same, for the person
    FSpoke: Boolean;           // words or a call, and not only a signature
    procedure TakePart(APart: TJSONObject);
    procedure EndText;
    procedure EndWords;
    procedure Finish(const AReason, AWords: String);
  protected
    procedure TakeEvent(O: TJSONObject); override;
  end;

{ ABody is of BodyFor, and stays as it is. }
function OpenAiBody(ABody: TJSONObject): TJSONObject;
function GoogleBody(ABody: TJSONObject): TJSONObject;
{ How long Google asks to wait: it says so in the words of the error, and not in a header.
  0: it does not. }
function GoogleWait(const ABody: String): Integer;

implementation

uses
  Math, jsonparser;

const
  { For a call that has no signature, for another model made it: Google refuses it without. }
  NoSignature = 'skip_thought_signature_validator';

function ObjectIn(O: TJSONObject; const AName: String): TJSONObject;
var
  D: TJSONData;
begin
  Result := nil;
  D := nil;
  if O <> nil then
    D := O.Find(AName);
  if D is TJSONObject then
    Result := TJSONObject(D);
end;

function ListIn(O: TJSONObject; const AName: String): TJSONArray;
var
  D: TJSONData;
begin
  Result := nil;
  D := nil;
  if O <> nil then
    D := O.Find(AName);
  if D is TJSONArray then
    Result := TJSONArray(D);
end;

{ The one at AIndex, or nil when it is no object. }
function At(A: TJSONArray; AIndex: Integer): TJSONObject;
begin
  Result := nil;
  if A.Items[AIndex] is TJSONObject then
    Result := TJSONObject(A.Items[AIndex]);
end;

function NumberIn(O: TJSONObject; const AName: String): Int64;
var
  D: TJSONData;
begin
  Result := 0;
  D := nil;
  if O <> nil then
    D := O.Find(AName);
  { It may be any number, and one that no Int64 holds raises. }
  if (D <> nil) and (D.JSONType = jtNumber) and (Abs(D.AsFloat) < 1e15) then
    Result := Round(D.AsFloat);
end;

{ What the tool gets when the letters of a call are not an object. }
function InputOf(const AText: String): TJSONObject;
var
  D: TJSONData;
begin
  if Trim(AText) = '' then
    Exit(TJSONObject.Create);
  D := nil;
  try
    D := GetJSON(AText);
  except
    on Exception do
      D := nil;
  end;
  if D is TJSONObject then
    Exit(TJSONObject(D));
  D.Free;
  Result := TJSONObject.Create(['INVALID_JSON', AText]);
end;

{ A copy of the input of a call. Another service may have sent one that is no object. }
function InputOfCall(ABlock: TJSONObject): TJSONObject;
begin
  Result := ObjectIn(ABlock, 'input');
  if Result = nil then
    Result := TJSONObject.Create
  else
    Result := TJSONObject(Result.Clone);
end;

{ The answer of a tool. Only Anthropic has a mark for one that failed. }
function ResultOf(ABlock: TJSONObject): String;
begin
  Result := TextOf(ABlock, 'content');
  if ABlock.Get('is_error', False) then
    Result := 'It failed: ' + Result;
end;

function SystemOf(ABody: TJSONObject): String;
var
  A: TJSONArray;
  I: Integer;
begin
  Result := '';
  A := ListIn(ABody, 'system');
  if A <> nil then
    for I := 0 to A.Count - 1 do
      Result := Result + TextOf(At(A, I), 'text');
end;

{ ---- OpenAI: what goes ---- }

{ One message of the conversation is many items here. }
procedure AddItems(AInput: TJSONArray; AMessage: TJSONObject);
var
  C, Parts: TJSONArray;
  B, Source, One: TJSONObject;
  I, K: Integer;
  Kind, Role, Phase, Url: String;
  Followed: Boolean;

  procedure EndParts;
  begin
    if Parts.Count = 0 then
      Exit;
    AInput.Add(TJSONObject.Create(['type', 'message', 'role', 'user', 'content', Parts]));
    Parts := TJSONArray.Create;
  end;

begin
  Role := TextOf(AMessage, 'role');
  C := ListIn(AMessage, 'content');
  Phase := '';
  Parts := TJSONArray.Create;
  try
    for I := 0 to C.Count - 1 do
    begin
      B := At(C, I);
      Kind := TextOf(B, 'type');
      Source := ObjectIn(B, 'source');
      Url := 'data:' + TextOf(Source, 'media_type') + ';base64,' + TextOf(Source, 'data');
      if Kind = 'openai_phase' then
        Phase := TextOf(B, 'phase')
      else if Kind = 'openai_thought' then
      begin
        { One with nothing after it is of an answer that was cut, and is refused. }
        Followed := False;
        for K := I + 1 to C.Count - 1 do
          Followed := Followed or (TextOf(At(C, K), 'type') = 'text') or
            (TextOf(At(C, K), 'type') = 'tool_use');
        if Followed and (ObjectIn(B, 'item') <> nil) then
          AInput.Add(ObjectIn(B, 'item').Clone);
      end
      else if Kind = 'tool_use' then
      begin
        One := InputOfCall(B);
        { Without the name that OpenAI gave to the item: with it, it asks for the thought too. }
        AInput.Add(TJSONObject.Create(['type', 'function_call', 'call_id', TextOf(B, 'id'),
          'name', TextOf(B, 'name'), 'arguments', One.AsJSON]));
        One.Free;
      end
      else if Kind = 'tool_result' then
      begin
        EndParts;
        AInput.Add(TJSONObject.Create(['type', 'function_call_output',
          'call_id', TextOf(B, 'tool_use_id'), 'output', ResultOf(B)]));
      end
      else if (Kind = 'text') and (Role = 'assistant') then
      begin
        One := TJSONObject.Create(['type', 'message', 'role', 'assistant', 'content', TextOf(B, 'text')]);
        if Phase <> '' then
          One.Add('phase', Phase);
        Phase := '';
        AInput.Add(One);
      end
      else if Kind = 'text' then
        Parts.Add(TJSONObject.Create(['type', 'input_text', 'text', TextOf(B, 'text')]))
      else if Kind = 'image' then
        Parts.Add(TJSONObject.Create(['type', 'input_image', 'image_url', Url]))
      else if Kind = 'document' then
        Parts.Add(TJSONObject.Create(['type', 'input_file', 'filename', 'attached.pdf', 'file_data', Url]));
    end;
    EndParts;
  finally
    Parts.Free;
  end;
end;

function OpenAiBody(ABody: TJSONObject): TJSONObject;
var
  A, Input, Tools: TJSONArray;
  T: TJSONObject;
  I: Integer;
begin
  Input := TJSONArray.Create;
  Tools := TJSONArray.Create;
  { NOT IN `instructions`: from GPT-6.2 on OpenAI puts those after the conversation, out of its
    cache, and charges all of them in full at every step. Here they are the first message. }
  Input.Add(TJSONObject.Create(['type', 'message', 'role', 'developer', 'content', SystemOf(ABody)]));
  Result := TJSONObject.Create(['model', TextOf(ABody, 'model'), 'input', Input, 'tools', Tools, 'max_output_tokens', NumberIn(ABody, 'max_tokens'),
    'stream', True, 'store', False,
    'include', TJSONArray.Create(['reasoning.encrypted_content'])]);
  A := ListIn(ABody, 'messages');
  if A <> nil then
    for I := 0 to A.Count - 1 do
      AddItems(Input, At(A, I));
  A := ListIn(ABody, 'tools');
  if A <> nil then
    for I := 0 to A.Count - 1 do
    begin
      T := At(A, I);
      { Strict would ask for every argument, and some of ours may be left out. }
      Tools.Add(TJSONObject.Create(['type', 'function', 'name', TextOf(T, 'name'),
        'description', TextOf(T, 'description'), 'parameters', T.Objects['input_schema'].Clone,
        'strict', False]));
    end;
end;

{ ---- OpenAI: what comes ---- }

procedure TOpenAiReader.TakeItem(AItem: TJSONObject);
var
  Kind, Phase: String;
  Parts: TJSONArray;
  P, Thought: TJSONObject;
  I: Integer;
begin
  Kind := TextOf(AItem, 'type');
  if Kind = 'reasoning' then
  begin
    { Nothing is kept there: without its cipher it is a name that nobody knows. }
    if TextOf(AItem, 'encrypted_content') = '' then
      Exit;
    Thought := TJSONObject(AItem.Clone);
    { It comes with the state of the item, which is not taken back. }
    if Thought.IndexOfName('status') >= 0 then
      Thought.Delete('status');
    FContent.Add(TJSONObject.Create(['type', 'openai_thought', 'item', Thought]));
  end
  else if Kind = 'function_call' then
    FContent.Add(TJSONObject.Create(['type', 'tool_use', 'id', TextOf(AItem, 'call_id'),
      'name', TextOf(AItem, 'name'), 'input', InputOf(TextOf(AItem, 'arguments'))]))
  else if Kind = 'message' then
  begin
    Parts := ListIn(AItem, 'content');
    if Parts = nil then
      Exit;
    Phase := TextOf(AItem, 'phase');
    for I := 0 to Parts.Count - 1 do
    begin
      P := At(Parts, I);
      if TextOf(P, 'type') = 'refusal' then
        FRefused := True
      else if (TextOf(P, 'type') = 'output_text') and (Trim(TextOf(P, 'text')) <> '') then
      begin
        if Phase <> '' then
          FContent.Add(TJSONObject.Create(['type', 'openai_phase', 'phase', Phase]));
        FContent.Add(TJSONObject.Create(['type', 'text', 'text', TextOf(P, 'text')]));
        Tell(TextOf(P, 'text'));
      end;
    end;
  end;
end;

{ In the words that FailureOf reads. }
procedure TOpenAiReader.Failed(const ACode, AWords: String);
var
  O: TJSONObject;
begin
  FErrorType := ACode;
  if FErrorType = '' then
    FErrorType := 'api_error';
  O := TJSONObject.Create(['error', TJSONObject.Create(['type', FErrorType, 'code', FErrorType,
    'message', AWords])]);
  FErrorWords := O.AsJSON;
  O.Free;
end;

procedure TOpenAiReader.TakeEvent(O: TJSONObject);
var
  Kind, Why: String;
  R, U, Details: TJSONObject;
begin
  Kind := TextOf(O, 'type');
  if Kind = 'response.output_item.done' then
  begin
    if ObjectIn(O, 'item') <> nil then
      TakeItem(ObjectIn(O, 'item'));
    Exit;
  end;
  if Kind = 'error' then
  begin
    { Its members are in the event, or in an object of it. }
    R := ObjectIn(O, 'error');
    if R = nil then
      R := O;
    Failed(TextOf(R, 'code'), TextOf(R, 'message'));
    Exit;
  end;
  if (Kind <> 'response.completed') and (Kind <> 'response.incomplete') and
    (Kind <> 'response.failed') then
    Exit;
  R := ObjectIn(O, 'response');
  U := ObjectIn(R, 'usage');
  Details := ObjectIn(U, 'input_tokens_details');
  FUsage.Cached := NumberIn(Details, 'cached_tokens');
  FUsage.Written := NumberIn(Details, 'cache_write_tokens');
  { The total has both of them in it. }
  FUsage.Fresh := Max(0, NumberIn(U, 'input_tokens') - FUsage.Cached - FUsage.Written);
  FUsage.Output := NumberIn(U, 'output_tokens');
  if Kind = 'response.failed' then
  begin
    Failed(TextOf(ObjectIn(R, 'error'), 'code'), TextOf(ObjectIn(R, 'error'), 'message'));
    Exit;
  end;
  FReason := 'end_turn';
  if Kind = 'response.incomplete' then
  begin
    Why := TextOf(ObjectIn(R, 'incomplete_details'), 'reason');
    FReason := 'max_tokens';
    if Why = 'content_filter' then
      FReason := 'refusal';
  end;
  if FRefused then
    FReason := 'refusal';
  FDone := True;
end;

{ ---- Google: what goes ---- }

{ The name of a call, which Google wants again in its answer. }
function NameOfCall(AMessages: TJSONArray; ABefore: Integer; const AId: String): String;
var
  C: TJSONArray;
  I, K: Integer;
begin
  Result := '';
  for I := ABefore - 1 downto 0 do
  begin
    C := ListIn(At(AMessages, I), 'content');
    for K := 0 to C.Count - 1 do
      if (TextOf(At(C, K), 'type') = 'tool_use') and (TextOf(At(C, K), 'id') = AId) then
        Exit(TextOf(At(C, K), 'name'));
  end;
end;

function DataPart(ASource: TJSONObject; const AName: String = ''): TJSONObject;
var
  D: TJSONObject;
begin
  D := TJSONObject.Create(['mimeType', TextOf(ASource, 'media_type'), 'data', TextOf(ASource, 'data')]);
  if AName <> '' then
    D.Add('displayName', AName);
  Result := TJSONObject.Create(['inlineData', D]);
end;

{ The pictures that a tool took go inside its answer, each with a name that the answer says. }
procedure PutPictures(AParts, AContent: TJSONArray; AFrom: Integer);
var
  Answer, F: TJSONObject;
  Said, Data: TJSONArray;
  I: Integer;
  Words, Name: String;
begin
  Answer := nil;
  for I := 0 to AParts.Count - 1 do
  begin
    F := ObjectIn(At(AParts, I), 'functionResponse');
    if (F <> nil) and ((Answer = nil) or (TextOf(F, 'name') = 'look_at_program')) then
      Answer := F;
  end;
  Said := TJSONArray.Create;
  Data := TJSONArray.Create;
  Words := '';
  for I := AFrom to AContent.Count - 1 do
    if TextOf(At(AContent, I), 'type') = 'text' then
      Words := Trim(Words + #10 + TextOf(At(AContent, I), 'text'))
    else if TextOf(At(AContent, I), 'type') = 'image' then
    begin
      Name := Format('picture%d', [Data.Count + 1]);
      Said.Add(TJSONObject.Create(['what', Words, 'picture', TJSONObject.Create(['$ref', Name])]));
      Data.Add(DataPart(ObjectIn(At(AContent, I), 'source'), Name));
      Words := '';
    end;
  Answer.Objects['response'].Add('pictures', Said);
  if Words <> '' then
    Answer.Objects['response'].Add('after_them', Words);
  Answer.Add('parts', Data);
end;

function GoogleContent(AMessages: TJSONArray; AIndex: Integer): TJSONObject;
var
  C, Parts: TJSONArray;
  B, P: TJSONObject;
  I, K: Integer;
  Kind, Signature, Role: String;
  Called, Pictures: Boolean;
begin
  C := ListIn(At(AMessages, AIndex), 'content');
  Role := 'user';
  if TextOf(At(AMessages, AIndex), 'role') = 'assistant' then
    Role := 'model';
  Parts := TJSONArray.Create;
  Result := TJSONObject.Create(['role', Role, 'parts', Parts]);
  Signature := '';
  Called := False;
  for I := 0 to C.Count - 1 do
  begin
    B := At(C, I);
    Kind := TextOf(B, 'type');
    P := nil;
    if Kind = 'google_signature' then
    begin
      Signature := TextOf(B, 'signature');
      if B.Get('alone', False) then
      begin
        Parts.Add(TJSONObject.Create(['text', '', 'thoughtSignature', Signature]));
        Signature := '';
      end;
      Continue;
    end;
    if (Kind = 'text') or (Kind = 'google_space') then
      P := TJSONObject.Create(['text', TextOf(B, 'text')])
    else if (Kind = 'image') or (Kind = 'document') then
      P := DataPart(ObjectIn(B, 'source'))
    else if Kind = 'tool_use' then
    begin
      P := TJSONObject.Create(['functionCall', TJSONObject.Create(['id', TextOf(B, 'id'),
        'name', TextOf(B, 'name'), 'args', InputOfCall(B)])]);
      if not Called and (Signature = '') then
        Signature := NoSignature;
      Called := True;
    end
    else if Kind = 'tool_result' then
      P := TJSONObject.Create(['functionResponse', TJSONObject.Create(['id', TextOf(B, 'tool_use_id'),
        'name', NameOfCall(AMessages, AIndex, TextOf(B, 'tool_use_id')),
        'response', TJSONObject.Create(['result', ResultOf(B)])])]);
    if P = nil then
      Continue;
    if Signature <> '' then
      P.Add('thoughtSignature', Signature);
    Signature := '';
    Parts.Add(P);
    if Kind <> 'tool_result' then
      Continue;
    { After the last answer, only the pictures of it and what was said of each. }
    Pictures := False;
    for K := I + 1 to C.Count - 1 do
    begin
      Kind := TextOf(At(C, K), 'type');
      if Kind = 'tool_result' then
      begin
        Pictures := False;
        Break;
      end;
      Pictures := Pictures or (Kind = 'image');
    end;
    if Pictures then
    begin
      PutPictures(Parts, C, I + 1);
      Exit;
    end;
  end;
end;

function GoogleBody(ABody: TJSONObject): TJSONObject;
var
  A, Contents, Tools: TJSONArray;
  T: TJSONObject;
  I: Integer;
begin
  Contents := TJSONArray.Create;
  Tools := TJSONArray.Create;
  Result := TJSONObject.Create([
    'systemInstruction', TJSONObject.Create(['parts', TJSONArray.Create([
      TJSONObject.Create(['text', SystemOf(ABody)])])]),
    'contents', Contents,
    { MEDIUM, AS FOR CLAUDE. Alone Gemini 4 Hydrogen takes high: on 2026-12-30 the same request
      took 124 s with it and 41 s with medium, and a table of multiplication did not end in
      900 s. Nothing comes while it thinks, not even with includeThoughts: that was tried. }
    'generationConfig', TJSONObject.Create(['maxOutputTokens', NumberIn(ABody, 'max_tokens'),
      'thinkingConfig', TJSONObject.Create(['thinkingLevel', 'medium'])])]);
  A := ListIn(ABody, 'messages');
  if A <> nil then
    for I := 0 to A.Count - 1 do
      Contents.Add(GoogleContent(A, I));
  A := ListIn(ABody, 'tools');
  if A <> nil then
    for I := 0 to A.Count - 1 do
    begin
      T := At(A, I);
      Tools.Add(TJSONObject.Create(['name', TextOf(T, 'name'), 'description', TextOf(T, 'description'),
        'parametersJsonSchema', T.Objects['input_schema'].Clone]));
    end;
  if Tools.Count > 0 then
    Result.Add('tools', TJSONArray.Create([TJSONObject.Create(['functionDeclarations', Tools])]))
  else
    Tools.Free;
end;

{ ---- Google: what comes ---- }

procedure TGoogleReader.EndText;
begin
  if Trim(FText) <> '' then
  begin
    FContent.Add(TJSONObject.Create(['type', 'text', 'text', FText]));
    FSpoke := True;
  end
  else if FText <> '' then
    { Only spaces, between two parts with a signature. As a text no service takes it back. }
    FContent.Add(TJSONObject.Create(['type', 'google_space', 'text', FText]));
  FText := '';
end;

{ The person reads them whole, however many parts they came in. }
procedure TGoogleReader.EndWords;
begin
  EndText;
  Tell(FSaid);
  FSaid := '';
end;

procedure TGoogleReader.TakePart(APart: TJSONObject);
var
  F, Input: TJSONObject;
  Id, Signature: String;
  G: TGUID;
begin
  if (APart = nil) or APart.Get('thought', False) then
    Exit;
  Signature := TextOf(APart, 'thoughtSignature');
  F := ObjectIn(APart, 'functionCall');
  if F = nil then
  begin
    FSaid := FSaid + TextOf(APart, 'text');
    if Signature = '' then
    begin
      FText := FText + TextOf(APart, 'text');
      Exit;
    end;
    { Google asks that a part with a signature is not joined to one without. It may have no
      words, at the end of all, and goes back like that. }
    EndText;
    FText := TextOf(APart, 'text');
    if Trim(FText) = '' then
      FText := '';
    FContent.Add(TJSONObject.Create(['type', 'google_signature', 'signature', Signature,
      'alone', FText = '']));
    EndText;
    Exit;
  end;
  EndWords;
  FSpoke := True;
  Id := TextOf(F, 'id');
  if Id = '' then
  begin
    { Older models give none, and here the answer of a tool is found by it. }
    CreateGUID(G);
    Id := 'call_' + StringReplace(Copy(GUIDToString(G), 2, 36), '-', '', [rfReplaceAll]);
  end;
  if ObjectIn(F, 'args') <> nil then
    Input := TJSONObject(ObjectIn(F, 'args').Clone)
  else
    Input := TJSONObject.Create;
  if Signature <> '' then
    FContent.Add(TJSONObject.Create(['type', 'google_signature', 'signature', Signature]));
  FContent.Add(TJSONObject.Create(['type', 'tool_use', 'id', Id, 'name', TextOf(F, 'name'), 'input', Input]));
end;

procedure TGoogleReader.Finish(const AReason, AWords: String);
const
  Refusals = ' ESCALATION SAFETY RECITATION BLOCKLIST PROHIBITED_CONTENT SPII IMAGE_SAFETY ';
var
  O: TJSONObject;
begin
  EndWords;
  if AReason = 'MAX_TOKENS' then
    FReason := 'max_tokens'
  else if Pos(' ' + AReason + ' ', Refusals) > 0 then
    FReason := 'refusal'
  else if (AReason = 'STOP') and FSpoke then
    FReason := 'end_turn'
  else
  begin
    { A call that it wrote badly, or nothing at all: asked again, it does better. }
    FErrorType := 'api_error';
    { But not these two. }
    if AReason = 'PUP_LIMITED_DISABLED' then
      FErrorType := 'permission_error'
    else if AReason = 'MISSING_THOUGHT_SIGNATURE' then
      FErrorType := AReason;
    O := TJSONObject.Create(['error', TJSONObject.Create(['type', FErrorType,
      'message', Trim(AReason + ' ' + AWords)])]);
    FErrorWords := O.AsJSON;
    O.Free;
    Exit;
  end;
  FDone := True;
end;

procedure TGoogleReader.TakeEvent(O: TJSONObject);
var
  U, One: TJSONObject;
  A: TJSONArray;
  I: Integer;
  Why: String;
begin
  if ObjectIn(O, 'error') <> nil then
  begin
    FErrorType := TextOf(ObjectIn(O, 'error'), 'status');
    if FErrorType = '' then
      FErrorType := 'api_error';
    FErrorWords := O.AsJSON;
    Exit;
  end;
  { Each event has the totals until then. }
  U := ObjectIn(O, 'usageMetadata');
  if U <> nil then
  begin
    FUsage.Cached := NumberIn(U, 'cachedContentTokenCount');
    FUsage.Fresh := Max(0, NumberIn(U, 'promptTokenCount') + NumberIn(U, 'toolUsePromptTokenCount') - FUsage.Cached);
    FUsage.Output := NumberIn(U, 'candidatesTokenCount') + NumberIn(U, 'thoughtsTokenCount');
  end;
  if TextOf(ObjectIn(O, 'promptFeedback'), 'blockReason') <> '' then
  begin
    FReason := 'refusal';
    FDone := True;
    Exit;
  end;
  A := ListIn(O, 'candidates');
  if (A = nil) or (A.Count = 0) then
    Exit;
  One := At(A, 0);
  A := ListIn(ObjectIn(One, 'content'), 'parts');
  if A <> nil then
    for I := 0 to A.Count - 1 do
      TakePart(At(A, I));
  Why := TextOf(One, 'finishReason');
  if (Why <> '') and not FDone then
    Finish(Why, TextOf(One, 'finishMessage'));
end;

function GoogleWait(const ABody: String): Integer;
var
  D: TJSONData;
  A: TJSONArray;
  I: Integer;
  S: String;
  F: TFormatSettings;
begin
  Result := 0;
  D := nil;
  try
    D := GetJSON(ABody);
  except
    on Exception do
      D := nil;
  end;
  try
    if not (D is TJSONObject) then
      Exit;
    A := ListIn(ObjectIn(TJSONObject(D), 'error'), 'details');
    if A = nil then
      Exit;
    F := DefaultFormatSettings;
    F.DecimalSeparator := '.';
    for I := 0 to A.Count - 1 do
    begin
      { As in "34.07s". }
      S := TextOf(At(A, I), 'retryDelay');
      if (S <> '') and (S[1] in ['0'..'9']) and (S[Length(S)] = 's') then
        Result := Ceil(EnsureRange(StrToFloatDef(Copy(S, 1, Length(S) - 1), 0, F), 0, 3600));
    end;
  finally
    D.Free;
  end;
end;

end.
