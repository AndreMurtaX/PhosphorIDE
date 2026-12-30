unit uaiclient;

{ FROM THE ASSISTANT OF OCTAFLEX STUDIO, by the same author.

  One request to the Messages API of Anthropic, or to a service that takes the same
  format, with the key of the person. For OpenAI and Google, uaiprotocol translates it on the
  way out and the answer on the way back. The answer comes
  in pieces (server-sent events) and is put together here as the API sent it, so that it can go
  back unchanged in the next request.

  On Windows it uses WinHTTP: the proxy and the certificates of Windows, and no other
  DLL. On Linux and macOS, the client of the FCL with HtmlTlsVerify. The key goes
  only in the header of a request to its own service, and a redirect is not followed.

  The reading of the events is based on StudioClaude, of HtmlViewerLaz (MIT, in
  LICENSE-HtmlViewerLaz.txt). }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, fpjson, uaiservices;

const
  { The first one is where the person begins. Prices of 2026-12-10. }
  MODELS: array[0..2] of record Id, Name: string; Input, Output, Cached: Double end = (
    (Id: 'claude-opus-5-6'; Name: 'Opus 5.6'; Input: 4; Output: 20; Cached: 0.2),
    (Id: 'claude-sonnet-5-6'; Name: 'Sonnet 5.6'; Input: 2; Output: 10; Cached: 0.1),
    (Id: 'claude-haiku-5-5'; Name: 'Haiku 5.5'; Input: 0.1; Output: 0.5; Cached: 0.01));

type
  { In US$ per million of tokens, above. Fresh is what was not in the cache. }
  TUsage = record
    Fresh, Cached, Written, Output: Int64;
    Cost: Double;               // US$, when the service tells it
  end;

  TFailure = (faNone, faStopped, faNetwork, faKey, faCredit, faDenied, faModel, faTooLarge,
    faTooMany, faSpending, faBusy, faRefused,
    { It does not take back what it thought before: it may be of another account. }
    faThoughts, faOther);

  TAnswer = record
    Failure: TFailure;
    Words: string;              // of the failure, for the person
    Wait: Integer;              // seconds the service asked for before another try
    Reason: string;             // stop_reason
    Content: TJSONArray;        // of who called; nil after a failure
    Usage: TUsage;
  end;

  TWordsEvent = procedure(const Words: string) of object;

  { The events of an answer, turned into its content. }
  TEventReader = class
  private
    FLine, FData: RawByteString;
    FOnNote: TWordsEvent;
    FQuiet: Boolean;
    procedure TakeLine;
    procedure TakeUsage(O: TJSONObject);
    function Block(O: TJSONObject; out Index: Integer): TJSONObject;
  protected
    FContent: TJSONArray;
    FInputs: TStringList;       // the input of each tool, as it arrives
    FUsage: TUsage;
    FReason, FErrorType, FErrorWords: string;
    FDone: Boolean;
    procedure TakeEvent(O: TJSONObject); virtual;
    { For the person, when it is more than spaces. }
    procedure Tell(const Words: string);
  public
    constructor Create; virtual;
    destructor Destroy; override;
    procedure Feed(const Bytes: RawByteString);
    { The content is of who calls. }
    function Take: TJSONArray;
    property Content: TJSONArray read FContent;
    property Usage: TUsage read FUsage;
    property Reason: string read FReason;
    property ErrorType: string read FErrorType;
    property ErrorWords: string read FErrorWords;
    { The last event came. }
    property Done: Boolean read FDone;
    { What it says while it works, whole. }
    property OnNote: TWordsEvent read FOnNote write FOnNote;
    { What it thinks is not told. From Anthropic these are short notes for the person; other services send all of it. }
    property Quiet: Boolean read FQuiet write FQuiet;
  end;

  TEventReaderClass = class of TEventReader;

  TAiClient = class
  private
    FKey, FOrigin: string;
    FKind: TServiceKind;
    FLock: TCriticalSection;
    FRequest: Pointer;
    FStopped: Boolean;
    FOnNote: TWordsEvent;
    { Without a Reader, the whole answer comes in Head. }
    function Post(const Verb, Path, Body: string; Reader: TEventReader; out Status, Wait: Integer; out Head: RawByteString;
      out Defect: string): Boolean;
    function Unreachable(const Defect: string): string;
  public
    { AOrigin: another one only for the tests, and only in this computer. }
    constructor Create(const AKey: string; AKind: TServiceKind = skAnthropic; const AOrigin: string = '');
    destructor Destroy; override;
    function Send(Body: TJSONObject): TAnswer;
    { What is not a conversation, such as the list of models. False: Words says why. }
    function Fetch(const Verb, Path, Body: string; out Text, Words: string): Boolean;
    { From any thread: Send returns at once. }
    procedure Stop;
    property Stopped: Boolean read FStopped;
    property OnNote: TWordsEvent read FOnNote write FOnNote;
  end;

function LooksLikeKey(const S: string; Kind: TServiceKind = skAnthropic): Boolean;
{ It is not of Kind, and looks like one of Other. }
function KeyOfAnother(const S: string; Kind: TServiceKind; out Other: TServiceKind): Boolean;
{ Without the key, whole or only its end. }
function WithoutKey(const S, Key: string): string;
{ Only http://127.0.0.1:port. }
function IsThisComputer(const Url: string): Boolean;
{ -1: the price is not known. }
function CostOf(const Model: string; const U: TUsage): Double;
procedure AddUsage(var Sum: TUsage; const U: TUsage);
{ A failure from the status and the body of the answer. }
function FailureOf(Status: Integer; const Body: string; out Words: string; Kind: TServiceKind = skAnthropic): TFailure;
{ What to do when the conversation does not fit in the model. }
function NoRoom(Kind: TServiceKind): string;
{ One of MODELS. }
function ClaudeModel(Index: Integer): TModelInfo;

{ A member of an object, or '' when it is not a text. }
function TextOf(O: TJSONObject; const Name: string): string;

implementation

uses
  {$ifdef WINDOWS}Windows,{$else}Sockets, ssockets, uriparser, fphttpclient, HtmlTlsVerify,{$endif}
  jsonparser, uaikeys, uaiprotocol;

resourcestring
  SNetwork = 'Could not reach %s: %s. Nothing was lost: check the internet connection and send it again.';
  SKey = '%s did not accept the key. Nothing was lost: set another one in the settings of the assistant, and send it again.';
  SFreeKey = '%s does not give this model to a key without billing. Turn billing on at %s, or choose another model.';
  SFreeDay = 'What %s gives of this model without billing is spent for today. Choose another model, turn billing on at %s, or continue tomorrow.';
  SNewKey = 'One that was just made may take a minute to work.';
  SRefused = 'The AI did not accept this request. Write it in another way.';
  SCredit = 'The account of %s has no credit left, or its payment has a problem. Add credit at %s, and send it again.';
  SDenied = 'The account of %s does not allow this: %s';
  SModel = 'This model is not available to the account. Choose another one in the settings of the assistant.';
  STooLarge = 'The conversation is too large for the service, and your request came back. Accept what you want to keep, and begin another one with New.';
  STooMany = '%s asked to wait: too many requests in a short time. Send it again in a minute.';
  SSpending = 'The account of %s reached its spending limit. Raise it at %s, in Limits, or wait for the next month.';
  SBusy = 'The service of %s is busy or has a problem now (%d). Nothing was lost: send it again in a few minutes.';
  SOther = '%s answered with an error (%d): %s';
  SItSaid = 'The reason, from %s';
  SOllamaClosed = 'Ollama did not answer in this computer: %s. Open Ollama, and send it again.';
  SOllamaRoom = 'The conversation does not fit in the context of this model. Raise "Context length" in the settings of Ollama to 64k or more, choose a model that takes more, or begin another conversation with New.';
  SCut = 'the connection ended before the answer did';
  SNoWay = 'could not find %s';
  SNoConnection = 'could not connect to %s';
  STooSlow = '%s took too long to answer';
  {$ifdef WINDOWS}
  SCertificate = 'Windows did not accept the certificate of %s';
  {$else}
  SCertificate = 'the certificate of %s was not accepted';
  {$endif}
  SBroke = 'the communication with %s failed (%d)';

function TextOf(O: TJSONObject; const Name: string): string;
var
  D: TJSONData;
begin
  D := nil;
  if O <> nil then
    D := O.Find(Name);
  if D is TJSONString then
    Result := D.AsString
  else
    Result := '';
end;

function ObjectOf(O: TJSONObject; const Name: string): TJSONObject;
var
  D: TJSONData;
begin
  D := nil;
  if O <> nil then
    D := O.Find(Name);
  if D is TJSONObject then
    Result := TJSONObject(D)
  else
    Result := nil;
end;

{ Nil when it is not an object. }
function ReadObject(const S: string): TJSONObject;
var
  D: TJSONData;
begin
  D := nil;
  try
    D := GetJSON(S);
  except
    on Exception do
      D := nil;
  end;
  if D is TJSONObject then
    Exit(TJSONObject(D));
  D.Free;
  Result := nil;
end;

function LooksLikeKey(const S: string; Kind: TServiceKind): Boolean;
const
  { In the middle of every key of OpenAI, and what tells an old one from a key of DeepSeek. }
  OPENAI_MARK = 'T3BlbkFJ';
var
  C: Char;
begin
  Result := (SERVICES[Kind].KeyStart <> '') and (Pos(SERVICES[Kind].KeyStart, S) = 1) and (Length(S) >= 30) and (Length(S) <= 400);
  { Google has two kinds of key, and its pages do not say how either begins: only what is plainly not one is
    refused. }
  if Kind = skGoogle then
    Result := (Length(S) >= 30) and (Length(S) <= 400) and (Pos('sk-', S) <> 1);
  for C in S do
    Result := Result and ((C in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_']) or ((Kind = skGoogle) and (C = '.')));
  { The keys of the others begin with sk- too, and have another mark after it, or are shorter. }
  if Kind = skDeepSeek then
    Result := Result and (Pos('-', S, Length(SERVICES[Kind].KeyStart) + 1) = 0) and (Pos(OPENAI_MARK, S) = 0);
  if Kind = skOpenAI then
    Result := Result and (Pos(SERVICES[skAnthropic].KeyStart, S) <> 1) and (Pos(SERVICES[skOpenRouter].KeyStart, S) <> 1) and
      (Length(S) >= 40);
end;

function KeyOfAnother(const S: string; Kind: TServiceKind; out Other: TServiceKind): Boolean;
var
  K: TServiceKind;
begin
  Result := False;
  Other := Kind;
  if LooksLikeKey(S, Kind) then
    Exit;
  for K in TServiceKind do
    if LooksLikeKey(S, K) and ((K <> skGoogle) or (Pos('AIza', S) = 1) or (Pos('AQ.', S) = 1)) then
    begin
      Other := K;
      Exit(True);
    end;
end;

function WithoutKey(const S, Key: string): string;
begin
  Result := S;
  if Length(Key) < 8 then
    Exit;
  Result := StringReplace(Result, Key, '[key]', [rfReplaceAll]);
  if Length(Key) > 24 then
    Result := StringReplace(Result, Copy(Key, Length(Key) - 19, 20), '[key]', [rfReplaceAll]);
end;

function IsThisComputer(const Url: string): Boolean;
const
  START = 'http://127.0.0.1:';
var
  Port: Integer;
begin
  Port := StrToIntDef(Copy(Url, Length(START) + 1, MaxInt), 0);
  Result := (Pos(START, Url) = 1) and (Port > 0) and (Port < 65536) and (START + IntToStr(Port) = Url);
end;

procedure AddUsage(var Sum: TUsage; const U: TUsage);
begin
  Inc(Sum.Fresh, U.Fresh);
  Inc(Sum.Cached, U.Cached);
  Inc(Sum.Written, U.Written);
  Inc(Sum.Output, U.Output);
end;

function CostOf(const Model: string; const U: TUsage): Double;
const
  { Of one request: from here on, Haiku costs five times as much. }
  HAIKU_STEP = 100000;
var
  I: Integer;
  Times: Double;
begin
  Result := -1;
  for I := 0 to High(MODELS) do
    if MODELS[I].Id = Model then
    begin
      Times := 1;
      if (I = High(MODELS)) and (U.Fresh + U.Cached + U.Written > HAIKU_STEP) then
        Times := 5;
      { To write in the cache costs a quarter more than to read what is new. }
      Result := Times * (U.Fresh * MODELS[I].Input + U.Written * MODELS[I].Input * 1.25 +
        U.Cached * MODELS[I].Cached + U.Output * MODELS[I].Output) / 1000000;
    end;
end;

function NoRoom(Kind: TServiceKind): string;
begin
  if Kind = skOllama then
    Result := SOllamaRoom
  else
    Result := STooLarge;
end;

function ClaudeModel(Index: Integer): TModelInfo;
begin
  Result := Default(TModelInfo);
  Result.Id := MODELS[Index].Id;
  Result.Name := MODELS[Index].Name;
  Result.Input := MODELS[Index].Input;
  Result.Output := MODELS[Index].Output;
  Result.Sees := True;
end;

{ Each service has its own words for a conversation that does not fit. }
function SaysTooLong(const Body: string): Boolean;
const
  Ways: array[0..7] of string = ('exceeds the maximum number of tokens', 'prompt is too long', 'context_length_exceeded',
    'context length', 'context window', 'context size', 'context limit', 'too many tokens');
var
  S, Low: string;
begin
  Result := False;
  Low := LowerCase(Body);
  for S in Ways do
    Result := Result or (Pos(S, Low) > 0);
end;

function FailureOf(Status: Integer; const Body: string; out Words: string; Kind: TServiceKind): TFailure;
var
  O, E: TJSONObject;
  What, Said, Code, Name: string;
  NoFree, NoDay: Boolean;

  function OneOf(const All: string): Boolean;
  begin
    Result := ((Code <> '') and (Pos(' ' + Code + ' ', All) > 0)) or ((What <> '') and (Pos(' ' + What + ' ', All) > 0));
  end;

begin
  Name := SERVICES[Kind].Name;
  O := ReadObject(Body);
  try
    E := ObjectOf(O, 'error');
    What := TextOf(E, 'type');
    Said := TextOf(E, 'message');
    Code := TextOf(ObjectOf(E, 'details'), 'error_code');
    { OpenAI says the reason in a code, and Google in a word of its own. }
    if Code = '' then
      Code := TextOf(E, 'code');
    if What = '' then
      What := TextOf(E, 'status');
  finally
    O.Free;
  end;
  { As it said on 2026-12-30: "Quota exceeded for metric: ...free_tier_input_token_count, limit: 0, model: x".
    With a limit that is not 0 there is something to wait for. }
  NoFree := (Kind = skGoogle) and (Status = 429) and (Pos('free_tier', Said) > 0) and (Pos('limit: 0,', Said) > 0);
  { And of the same day: "quotaId": "GenerateRequestsPerDayPerProjectPerModel-FreeTier", with hours to wait. }
  NoDay := (Kind = skGoogle) and (Status = 429) and (Pos('PerDay', Body) > 0) and (Pos('FreeTier', Body) > 0);
  if OneOf(' invalid_encrypted_content MISSING_THOUGHT_SIGNATURE ') or
    ((Kind = skGoogle) and (Status = 400) and ((Pos('thought_signature', LowerCase(Said)) > 0) or
    (Pos('thought signature', LowerCase(Said)) > 0))) then
    Result := faThoughts
  { OpenAI says so of a request that its rules stop, and that the same one is not to be sent again.
    A picture that they stop is another matter: it may be one of ours, and goes out alone. }
  else if (Kind = skOpenAI) and ((Code = 'invalid_prompt') or
    ((Pos('_policy', Code) > 0) and (Pos('image_', Code) <> 1))) then
    Result := faRefused
  else if (Status = 401) or OneOf(' authentication_error invalid_api_key UNAUTHENTICATED ') or
    { Google says this one with a 400, as a wrong request. }
    (Pos('API_KEY_INVALID', Body) > 0) then
    Result := faKey
  else if OneOf(' enforced_spend_limit_reached organization_spend_limit_exceeded project_spend_limit_exceeded ' +
    'api_key_spend_limit_exceeded organization_usage_limit_exceeded ') then
    Result := faSpending
  { OpenAI says these with a 429, as if it were enough to wait. }
  else if NoFree or NoDay or (Status = 402) or OneOf(' billing_error credit_balance_exhausted billing_not_active insufficient_quota ') or
    { Anthropic says this one with a 400, as a wrong request. }
    (Pos('credit balance is too low', Said) > 0) then
    Result := faCredit
  else if (Status = 403) or OneOf(' permission_error PERMISSION_DENIED ') then
    Result := faDenied
  else if (Status = 404) or OneOf(' not_found_error model_not_found NOT_FOUND ') then
    Result := faModel
  else if (Status = 413) or (What = 'request_too_large') or
    ((Status <> 429) and SaysTooLong(Body)) then
    Result := faTooLarge
  else if (Status = 429) or OneOf(' rate_limit_error rate_limit_exceeded slow_down RESOURCE_EXHAUSTED ') then
    Result := faTooMany
  else if (Status >= 500) or OneOf(' overloaded_error api_error timeout_error server_error server_is_overloaded UNAVAILABLE INTERNAL DEADLINE_EXCEEDED ') then
    Result := faBusy
  else
    Result := faOther;
  case Result of
    faKey:
      begin
        Words := Format(SKey, [Name]);
        if Kind = skGoogle then
          Words := Words + ' ' + SNewKey;
      end;
    faRefused: Words := SRefused;
    faCredit:
      if NoFree then
        Words := Format(SFreeKey, [Name, SERVICES[Kind].Billing])
      else if NoDay then
        Words := Format(SFreeDay, [Name, SERVICES[Kind].Billing])
      else
        Words := Format(SCredit, [Name, SERVICES[Kind].Billing]);
    faSpending: Words := Format(SSpending, [Name, SiteOf(Kind)]);
    faDenied: Words := Format(SDenied, [Name, Said]);
    faModel: Words := SModel;
    faTooLarge: Words := NoRoom(Kind);
    faTooMany: Words := Format(STooMany, [Name]);
    faBusy: Words := Format(SBusy, [Name, Status]);
  else
    Words := Format(SOther, [Name, Status, Said]);
  end;
  { The reason may be one that waiting does not solve, such as a model that does not fit in the memory. }
  if ((Kind <> skAnthropic) and (Result in [faBusy, faModel, faRefused])) or
    { The limit may be of a longer time, and then a minute is not enough. }
    ((Kind in [skOpenAI, skGoogle]) and (Result = faTooMany)) then
  begin
    if Said <> '' then
      Words := Words + ' ' + Format(SItSaid, [Name + ', "' + Copy(Said, 1, 400) + '"'])
    else if Result = faModel then
      Words := Name + ': ' + Words;
  end;
end;

{ ---- the events ---- }

constructor TEventReader.Create;
begin
  FContent := TJSONArray.Create;
  FInputs := TStringList.Create;
end;

destructor TEventReader.Destroy;
begin
  FContent.Free;
  FInputs.Free;
  inherited Destroy;
end;

function TEventReader.Take: TJSONArray;
begin
  Result := FContent;
  FContent := TJSONArray.Create;
end;

procedure TEventReader.Feed(const Bytes: RawByteString);
var
  I, Start: Integer;
begin
  Start := 1;
  for I := 1 to Length(Bytes) do
    if Bytes[I] = #10 then
    begin
      FLine := FLine + Copy(Bytes, Start, I - Start);
      TakeLine;
      FLine := '';
      Start := I + 1;
    end;
  FLine := FLine + Copy(Bytes, Start, MaxInt);
end;

procedure TEventReader.TakeLine;
var
  O: TJSONObject;
begin
  if (FLine <> '') and (FLine[Length(FLine)] = #13) then
    SetLength(FLine, Length(FLine) - 1);
  if Pos('data:', FLine) = 1 then
  begin
    if FData <> '' then
      FData := FData + #10;
    FData := FData + TrimLeft(Copy(FLine, 6, MaxInt));
  end;
  if (FLine <> '') or (FData = '') then
    Exit;
  O := ReadObject(FData);
  FData := '';
  if O <> nil then
    try
      TakeEvent(O);
    finally
      O.Free;
    end;
end;

procedure TEventReader.Tell(const Words: string);
begin
  if Assigned(FOnNote) and (Trim(Words) <> '') then
    FOnNote(Trim(Words));
end;

procedure TEventReader.TakeUsage(O: TJSONObject);
var
  D: TJSONData;

  procedure One(const Name: string; var Value: Int64);
  var
    D: TJSONData;
  begin
    D := O.Find(Name);
    if (D <> nil) and (D.JSONType = jtNumber) then
      Value := D.AsInt64;
  end;

begin
  if O = nil then
    Exit;
  { The last event brings the totals again: what is there counts. }
  One('input_tokens', FUsage.Fresh);
  One('cache_read_input_tokens', FUsage.Cached);
  One('cache_creation_input_tokens', FUsage.Written);
  One('output_tokens', FUsage.Output);
  D := O.Find('cost');
  if (D <> nil) and (D.JSONType = jtNumber) then
    FUsage.Cost := D.AsFloat;
end;

function TEventReader.Block(O: TJSONObject; out Index: Integer): TJSONObject;
begin
  Result := nil;
  Index := O.Get('index', -1);
  if (Index >= 0) and (Index < FContent.Count) then
    Result := FContent.Objects[Index];
end;

procedure TEventReader.TakeEvent(O: TJSONObject);
var
  Kind, Piece: string;
  B, D, Input: TJSONObject;
  I: Integer;

  procedure Add(const Name, Words: string);
  begin
    B.Strings[Name] := TextOf(B, Name) + Words;
  end;

begin
  Kind := TextOf(O, 'type');
  if Kind = 'message_start' then
    TakeUsage(ObjectOf(ObjectOf(O, 'message'), 'usage'))
  else if Kind = 'content_block_start' then
  begin
    D := ObjectOf(O, 'content_block');
    if (D <> nil) and (O.Get('index', -1) = FContent.Count) then
    begin
      FContent.Add(D.Clone);
      FInputs.Add('');
    end;
  end
  else if Kind = 'content_block_delta' then
  begin
    B := Block(O, I);
    D := ObjectOf(O, 'delta');
    if (B = nil) or (D = nil) then
      Exit;
    Piece := TextOf(D, 'type');
    if Piece = 'text_delta' then
      Add('text', TextOf(D, 'text'))
    else if Piece = 'thinking_delta' then
      Add('thinking', TextOf(D, 'thinking'))
    else if Piece = 'signature_delta' then
      Add('signature', TextOf(D, 'signature'))
    else if Piece = 'input_json_delta' then
      FInputs[I] := FInputs[I] + TextOf(D, 'partial_json');
  end
  else if Kind = 'content_block_stop' then
  begin
    B := Block(O, I);
    if B = nil then
      Exit;
    Piece := TextOf(B, 'type');
    if (Piece = 'tool_use') and (Trim(FInputs[I]) <> '') then
    begin
      Input := ReadObject(FInputs[I]);
      { The tool tells the AI what is wrong, and it writes it again. }
      if Input = nil then
        Input := TJSONObject.Create(['INVALID_JSON', FInputs[I]]);
      B.Elements['input'] := Input;
    end
    else if not FQuiet and (Piece = 'thinking') then
      Tell(TextOf(B, 'thinking'))
    else if Piece = 'text' then
      Tell(TextOf(B, 'text'));
  end
  else if Kind = 'message_delta' then
  begin
    Piece := TextOf(ObjectOf(O, 'delta'), 'stop_reason');
    if Piece <> '' then
      FReason := Piece;
    TakeUsage(ObjectOf(O, 'usage'));
  end
  else if Kind = 'message_stop' then
    FDone := True
  else if Kind = 'error' then
  begin
    FErrorType := TextOf(ObjectOf(O, 'error'), 'type');
    FErrorWords := O.AsJSON;
  end;
end;

{ ---- the request ---- }

constructor TAiClient.Create(const AKey: string; AKind: TServiceKind; const AOrigin: string);
begin
  if (AOrigin <> '') and not IsThisComputer(AOrigin) then
    raise Exception.Create('only ' + SERVICES[AKind].Origin);
  FKind := AKind;
  FKey := AKey;
  UniqueString(FKey);
  FOrigin := AOrigin;
  if FOrigin = '' then
    FOrigin := SERVICES[AKind].Origin;
  FLock := SyncObjs.TCriticalSection.Create;
end;

destructor TAiClient.Destroy;
begin
  Wipe(FKey);
  FLock.Free;
  inherited Destroy;
end;

function TAiClient.Unreachable(const Defect: string): string;
begin
  if FKind = skOllama then
    Result := Format(SOllamaClosed, [Defect])
  else
    Result := Format(SNetwork, [SERVICES[FKind].Name, Defect]);
end;

function TAiClient.Fetch(const Verb, Path, Body: string; out Text, Words: string): Boolean;
var
  Status, Wait: Integer;
  Head: RawByteString;
  Defect: string;
begin
  Words := '';
  Result := Post(Verb, Path, Body, nil, Status, Wait, Head, Defect) and not FStopped;
  Text := Head;
  if not Result then
    Words := Unreachable(Defect)
  else if Status <> 200 then
  begin
    Result := False;
    FailureOf(Status, Text, Words, FKind);
  end;
end;

function TAiClient.Send(Body: TJSONObject): TAnswer;
var
  Reader: TEventReader;
  Status: Integer;
  Head: RawByteString;
  Defect, Path: string;
  Sent: Boolean;
  Own: TJSONObject;            // the request, in the format of the service
begin
  Result := Default(TAnswer);
  Path := SERVICES[FKind].Path;
  Own := nil;
  case FKind of
    skOpenAI: Reader := TOpenAiReader.Create;
    skGoogle: Reader := TGoogleReader.Create;
  else
    Reader := TEventReader.Create;
  end;
  try
    if FKind = skOpenAI then
      Own := OpenAiBody(Body)
    else if FKind = skGoogle then
    begin
      Own := GoogleBody(Body);
      Path := Format(Path, [TextOf(Body, 'model')]);
    end;
    if Own <> nil then
      Body := Own;
    Reader.OnNote := FOnNote;
    Reader.Quiet := FKind <> skAnthropic;
    Sent := Post('POST', Path, Body.AsJSON, Reader, Status, Result.Wait, Head, Defect);
    Result.Usage := Reader.Usage;
    if (FKind = skGoogle) and (Result.Wait = 0) and (Head <> '') then
      Result.Wait := GoogleWait(Head);
    if FStopped then
      Result.Failure := faStopped
    else if Sent and (Status <> 200) then
      Result.Failure := FailureOf(Status, Head, Result.Words, FKind)
    else if Reader.ErrorType <> '' then
      Result.Failure := FailureOf(0, Reader.ErrorWords, Result.Words, FKind)
    else if not Sent or not Reader.Done then
    begin
      Result.Failure := faNetwork;
      if Defect = '' then
        Defect := SCut;
      Result.Words := Unreachable(Defect);
    end
    else
    begin
      Result.Reason := Reader.Reason;
      Result.Content := Reader.Take;
    end;
    Result.Words := WithoutKey(Result.Words, FKey);
  finally
    Reader.Free;
    Own.Free;
  end;
end;

const
  TO_CONNECT = 15000;
  { The service sends something every few seconds while the AI thinks. }
  TO_ANSWER = 180000;
  { A model in this computer first reads all the instructions, and says nothing meanwhile. }
  TO_ANSWER_HERE = 1800000;
  TO_ANSWER_SILENT = 1200000;
  MOST_HEAD = 65536;
  MOST_WHOLE = 32 * 1024 * 1024;
  VERSION = '2026-10-21';
  OTHERS_VERSION = '2023-06-01';
  BETAS = 'server-side-fallback-2026-07-01,thinking-display-updates-2026-08-18';

function LongestWait(Kind: TServiceKind): Integer;
begin
  Result := TO_ANSWER;
  if Kind = skOllama then
    Result := TO_ANSWER_HERE;
  { They may think in silence. Google asks for 20 minutes; OpenAI does not say. }
  if Kind in [skOpenAI, skGoogle] then
    Result := TO_ANSWER_SILENT;
end;

{ Talks: a request of the conversation. The list of OpenRouter with the version of Anthropic comes without prices.
  The names and the values, by turns. The key goes only to its own service. }
function HeadersOf(Kind: TServiceKind; const Key: string; Talks: Boolean): TStringArray;
begin
  Result := TStringArray.Create('content-type', 'application/json', 'accept', 'text/event-stream');
  case Kind of
    skAnthropic: Result := Concat(Result, TStringArray.Create('anthropic-version', VERSION, 'anthropic-beta', BETAS, 'x-api-key', Key));
    skOpenAI: Result := Concat(Result, TStringArray.Create('authorization', 'Bearer ' + Key));
    skGoogle: Result := Concat(Result, TStringArray.Create('x-goog-api-key', Key));
    skOpenRouter:
      begin
        if Talks then
          Result := Concat(Result, TStringArray.Create('anthropic-version', OTHERS_VERSION))
        else
          Result[3] := 'application/json';
        if Key <> '' then
          Result := Concat(Result, TStringArray.Create('authorization', 'Bearer ' + Key));
      end;
    skDeepSeek: Result := Concat(Result, TStringArray.Create('anthropic-version', OTHERS_VERSION, 'authorization', 'Bearer ' + Key));
    skOllama: Result := Concat(Result, TStringArray.Create('anthropic-version', OTHERS_VERSION));
  end;
end;

{ Where the letters of an answer go. }
procedure Arrived(const Part: RawByteString; Status: Integer; Reader: TEventReader; var Head: RawByteString);
begin
  if (Status = 200) and (Reader <> nil) then
    Reader.Feed(Part)
  else if (Length(Head) < MOST_HEAD) or ((Status = 200) and (Length(Head) < MOST_WHOLE)) then
    Head := Head + Part;
end;

{$ifdef WINDOWS}

const
  winhttp = 'winhttp.dll';
  AUTOMATIC_PROXY = 4;
  NO_PROXY = 1;
  SECURE = $00800000;
  FEATURE = 63;                // WINHTTP_OPTION_DISABLE_FEATURE
  NO_COOKIES_NO_REDIRECTS = 3;
  READ_STATUS = 19 or $20000000;
  READ_WAIT = 36;              // Retry-After; as a text, because as a number Windows gives none

function WinHttpOpen(Agent: PWideChar; Access: DWORD; Proxy, Bypass: PWideChar; Flags: DWORD): Pointer; stdcall; external winhttp;
function WinHttpConnect(Session: Pointer; Host: PWideChar; Port: Word; Reserved: DWORD): Pointer; stdcall; external winhttp;
function WinHttpOpenRequest(Connection: Pointer; Verb, Path, Version_, Referrer: PWideChar; Types: Pointer; Flags: DWORD): Pointer; stdcall; external winhttp;
function WinHttpSetOption(H: Pointer; Option: DWORD; Data: Pointer; Size: DWORD): BOOL; stdcall; external winhttp;
function WinHttpSetTimeouts(H: Pointer; Resolve, Connect, Send_, Receive: Integer): BOOL; stdcall; external winhttp;
function WinHttpSendRequest(Request: Pointer; Headers: PWideChar; Size: DWORD; Data: Pointer; DataSize, Total: DWORD; Context: PtrUInt): BOOL; stdcall; external winhttp;
function WinHttpReceiveResponse(Request, Reserved: Pointer): BOOL; stdcall; external winhttp;
function WinHttpQueryHeaders(Request: Pointer; Which: DWORD; Name: PWideChar; Data: Pointer; Size, Index: PDWORD): BOOL; stdcall; external winhttp;
function WinHttpReadData(Request, Data: Pointer; Size: DWORD; Read_: PDWORD): BOOL; stdcall; external winhttp;
function WinHttpQueryAuthSchemes(Request: Pointer; Accepted, First, Target: PDWORD): BOOL; stdcall; external winhttp;
function WinHttpSetCredentials(Request: Pointer; Target, Scheme: DWORD; User, Password: PWideChar; Reserved: Pointer): BOOL; stdcall; external winhttp;
function WinHttpCloseHandle(H: Pointer): BOOL; stdcall; external winhttp;

function Trouble(Code: DWORD; const Host: string): string;
begin
  case Code of
    12002: Result := Format(STooSlow, [Host]);
    12007: Result := Format(SNoWay, [Host]);
    12029: Result := Format(SNoConnection, [Host]);
    12030, 12152: Result := SCut;
    12037, 12038, 12045, 12057, 12157, 12169, 12170, 12175, 12179: Result := Format(SCertificate, [Host]);
  else
    Result := Format(SBroke, [Host, Code]);
  end;
end;

procedure TAiClient.Stop;
begin
  FLock.Enter;
  try
    FStopped := True;
    { What waits for the answer in the other thread ends at once. }
    if FRequest <> nil then
      WinHttpCloseHandle(FRequest);
    FRequest := nil;
  finally
    FLock.Leave;
  end;
end;

{ False: no answer, and Defect says why. }
function TAiClient.Post(const Verb, Path, Body: string; Reader: TEventReader; out Status, Wait: Integer; out Head: RawByteString;
  out Defect: string): Boolean;
var
  Session, Connection, Request: Pointer;
  Host: string;
  Headers: UnicodeString;
  Names: TStringArray;
  I: Integer;
  Port: Word;
  Access, Flags, Size, Number, Accepted, First, Target, Off: DWORD;
  Tries: Integer;
  Part: RawByteString;
  Later: array[0..31] of WideChar;

  function Fail: Boolean;
  begin
    Defect := Trouble(GetLastError, Host);
    Result := False;
  end;

begin
  Result := False;
  Status := 0;
  Wait := 0;
  Head := '';
  Defect := '';
  Host := Copy(FOrigin, Pos('://', FOrigin) + 3, MaxInt);
  Port := 443;
  Flags := SECURE;
  if Pos('https://', FOrigin) <> 1 then
  begin
    Port := StrToInt(Copy(Host, Pos(':', Host) + 1, MaxInt));
    SetLength(Host, Pos(':', Host) - 1);
    Flags := 0;
  end;
  Connection := nil;
  Request := nil;
  Access := AUTOMATIC_PROXY;
  if FKind = skOllama then
    Access := NO_PROXY;
  Session := WinHttpOpen('PhosphorIDE/1', Access, nil, nil, 0);
  if Session = nil then
    Exit(Fail);
  try
    WinHttpSetTimeouts(Session, TO_CONNECT, TO_CONNECT, LongestWait(FKind), LongestWait(FKind));
    Connection := WinHttpConnect(Session, PWideChar(UTF8Decode(Host)), Port, 0);
    if Connection = nil then
      Exit(Fail);
    Request := WinHttpOpenRequest(Connection, PWideChar(UTF8Decode(Verb)), PWideChar(UTF8Decode(Path)), nil, nil, nil, Flags);
    if Request = nil then
      Exit(Fail);
    FLock.Enter;
    try
      FRequest := Request;
      if FStopped then
        Exit;
    finally
      FLock.Leave;
    end;
    { Another address would take the key with it. }
    Off := NO_COOKIES_NO_REDIRECTS;
    if not WinHttpSetOption(Request, FEATURE, @Off, SizeOf(Off)) then
      Exit(Fail);
    Names := HeadersOf(FKind, FKey, Verb = 'POST');
    Headers := '';
    for I := 0 to High(Names) div 2 do
    begin
      if I > 0 then
        Headers := Headers + #13#10;
      Headers := Headers + UTF8Decode(Names[2 * I] + ': ' + Names[2 * I + 1]);
    end;
    Wipe(Names[High(Names)]);
    try
      for Tries := 1 to 3 do
      begin
        if not WinHttpSendRequest(Request, PWideChar(Headers), Length(Headers), PAnsiChar(Body), Length(Body), Length(Body), 0) or
          not WinHttpReceiveResponse(Request, nil) then
          Exit(Fail);
        Number := 0;
        Size := SizeOf(Number);
        if not WinHttpQueryHeaders(Request, READ_STATUS, nil, @Number, @Size, nil) then
          Exit(Fail);
        Status := Number;
        { The proxy of a company that wants to know who is using the computer. }
        if (Status <> 407) or not WinHttpQueryAuthSchemes(Request, @Accepted, @First, @Target) or (Target <> 1) or
          (Accepted and $12 = 0) then
          Break;
        First := $10;
        if Accepted and $10 = 0 then
          First := 2;
        if not WinHttpSetCredentials(Request, 1, First, nil, nil, nil) then
          Break;
      end;
    finally
      UniqueString(Headers);
      for I := 1 to Length(Headers) do
        Headers[I] := #0;
    end;
    Size := SizeOf(Later);
    if WinHttpQueryHeaders(Request, READ_WAIT, nil, @Later[0], @Size, nil) then
      Wait := StrToIntDef(Trim(UTF8Encode(UnicodeString(PWideChar(@Later[0])))), 0);
    if (Wait < 0) or (Wait >= 3600) then
      Wait := 0;
    Part := '';
    repeat
      SetLength(Part, 16384);
      if not WinHttpReadData(Request, @Part[1], Length(Part), @Number) then
        Exit(Fail);
      SetLength(Part, Number);
      Arrived(Part, Status, Reader, Head);
    until Number = 0;
    Result := True;
  finally
    FLock.Enter;
    try
      { Nil when Stop closed it. }
      if FRequest <> nil then
        WinHttpCloseHandle(FRequest);
      FRequest := nil;
    finally
      FLock.Leave;
    end;
    if Connection <> nil then
      WinHttpCloseHandle(Connection);
    WinHttpCloseHandle(Session);
  end;
end;

{$else}

type
  EStopped = class(Exception);

  { Keeps the connection, to end it from another thread. }
  THttp = class(TFPHTTPClient)
  private
    FHandler: TSocketHandler;
  protected
    function GetSocketHandler(const UseSSL: Boolean): TSocketHandler; override;
    procedure SendRequest(const AMethod: string; URI: TURI); override;
  public
    procedure Break_;
  end;

  { Gives each part of the answer as it arrives. }
  TArriving = class(TStream)
  public
    Owner: TAiClient;
    Http: THttp;
    Reader: TEventReader;
    Head: RawByteString;
    function Write(const Buffer; Count: LongInt): LongInt; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
  end;

function THttp.GetSocketHandler(const UseSSL: Boolean): TSocketHandler;
begin
  Result := inherited GetSocketHandler(UseSSL);
  FHandler := Result;
end;

{ ParseURI (FPC 3.2.2) takes no last name that has a colon, as the one of Google does: all of it
  stays in the path, and the request goes with a / at its end. Found on Linux on 2026-12-30;
  Windows has a client of its own. }
procedure THttp.SendRequest(const AMethod: string; URI: TURI);
var
  P: Integer;
begin
  P := LastDelimiter('/', URI.Path);
  if (URI.Document = '') and (P > 0) and (P < Length(URI.Path)) then
  begin
    URI.Document := Copy(URI.Path, P + 1, MaxInt);
    SetLength(URI.Path, P);
  end;
  inherited SendRequest(AMethod, URI);
end;

{ The read that waits in the other thread ends at once. }
procedure THttp.Break_;
begin
  Terminate;
  if (FHandler <> nil) and (FHandler.Socket <> nil) then
    fpShutdown(FHandler.Socket.Handle, 2);
end;

function TArriving.Write(const Buffer; Count: LongInt): LongInt;
var
  Part: RawByteString;
begin
  if Owner.FStopped then
    raise EStopped.Create('stopped');
  SetString(Part, PAnsiChar(@Buffer), Count);
  Arrived(Part, Http.ResponseStatusCode, Reader, Head);
  Result := Count;
end;

function TArriving.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  Result := 0;
end;

procedure TAiClient.Stop;
begin
  FLock.Enter;
  try
    FStopped := True;
    if FRequest <> nil then
      THttp(FRequest).Break_;
  finally
    FLock.Leave;
  end;
end;

{ False: no answer, and Defect says why. }
function TAiClient.Post(const Verb, Path, Body: string; Reader: TEventReader; out Status, Wait: Integer; out Head: RawByteString;
  out Defect: string): Boolean;
var
  Http: THttp;
  Arriving: TArriving;
  Host: string;
  Names: TStringArray;
  I: Integer;
begin
  Result := False;
  Status := 0;
  Wait := 0;
  Head := '';
  Defect := '';
  Host := Copy(FOrigin, Pos('://', FOrigin) + 3, MaxInt);
  Http := THttp.Create(nil);
  Arriving := TArriving.Create;
  try
    Arriving.Owner := Self;
    Arriving.Http := Http;
    Arriving.Reader := Reader;
    Http.ConnectTimeout := TO_CONNECT;
    Http.IOTimeout := LongestWait(FKind);
    { Another address would take the key with it. }
    Http.AllowRedirect := False;
    Http.AddHeader('User-Agent', 'PhosphorIDE/1');
    Names := HeadersOf(FKind, FKey, Verb = 'POST');
    for I := 0 to High(Names) div 2 do
      Http.AddHeader(Names[2 * I], Names[2 * I + 1]);
    Http.RequestBody := TRawByteStringStream.Create(Body);
    FLock.Enter;
    try
      if FStopped then
        Exit;
      FRequest := Http;
    finally
      FLock.Leave;
    end;
    try
      Http.HTTPMethod(Verb, FOrigin + Path, Arriving, []);
      Status := Http.ResponseStatusCode;
      Wait := StrToIntDef(Trim(Http.GetHeader(Http.ResponseHeaders, 'Retry-After')), 0);
      if (Wait < 0) or (Wait >= 3600) then
        Wait := 0;
      Head := Arriving.Head;
      Result := Status <> 0;
      if not Result then
        Defect := SCut;
    except
      on E: ETlsVerifyError do
        Defect := Format(SCertificate, [Host]) + ' (' + E.Message + ')';
      on E: ESocketError do
        case E.Code of
          seHostNotFound: Defect := Format(SNoWay, [Host]);
          seConnectFailed, seConnectTimeOut: Defect := Format(SNoConnection, [Host]);
          seIOTimeOut: Defect := Format(STooSlow, [Host]);
        else
          Defect := Format(SNoConnection, [Host]) + ' (' + E.Message + ')';
        end;
      on E: Exception do
        Defect := SCut;
    end;
  finally
    FLock.Enter;
    FRequest := nil;
    FLock.Leave;
    Http.RequestBody.Free;
    Http.RequestBody := nil;
    Http.Free;
    Arriving.Free;
  end;
end;

{ Only what the system trusts: HtmlTlsVerify takes more from a variable, for who
  develops it. }
initialization
  TlsClearExtraAnchors;

{$endif}

end.
