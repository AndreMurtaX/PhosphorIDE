{ ---------------------------------------------------------- the assistant - }

const
  TestKey = 'sk-an' + 't-test-0123456789abcdefghijklmnopqrstuv';

{ A failure in one word, so that a check that is red says which one it was. }
function FailureName(A: TFailure): String;
begin
  WriteStr(Result, A);
end;

procedure TestAiServices;
var
  L: TModels;
  M, N: TModelInfo;
  Names: TStringArray;
begin
  Group('uaiservices: which models there are');

  L := OpenRouterModels('{"data":[' +
    '{"id":"x/plain","name":"Plain","supported_parameters":["tools"],"endpoints":["/api/v1/messages"],' +
    '"pricing":{"prompt":"0.000002","completion":"0.00001"},"architecture":{"input_modalities":["image"]},' +
    '"top_provider":{"max_completion_tokens":8000}},' +
    '{"id":"x/no-tools","name":"No","supported_parameters":[],"endpoints":["/api/v1/messages"]},' +
    '{"id":"~openai/newest","name":"Newest","supported_parameters":["tools"],"endpoints":["/api/v1/messages"],' +
    '"pricing":{"prompt":"-1","completion":"x"}}]}');
  CheckEqInt('only the ones that call tools', 2, Length(L));
  CheckEq('the newest of a known company first', '~openai/newest', L[0].Id);
  Check('a price that is not one is not known', (L[0].Input < 0) and (L[0].Output < 0));
  Check('a price is of a million', Abs(L[1].Input - 2) + Abs(L[1].Output - 10) < 1e-9);
  Check('it says who sees pictures', L[1].Sees and not L[0].Sees);
  CheckEqInt('and how much it writes', 8000, L[1].MostOut);
  CheckEqInt('what is not a list has none', 0, Length(OpenRouterModels('<html>')));

  Names := OllamaNames('{"models":[{"name":"a:7b"},{"name":""},{"x":1}]}');
  CheckEqInt('the models of this computer', 1, Length(Names));
  Check('one that calls tools', OllamaModel('a', '{"capabilities":["tools","vision"]}', M) and M.Sees);
  Check('and one that does not', not OllamaModel('a', '{"capabilities":["completion"]}', M));
  Check('one that runs in the servers of Ollama is not of this computer',
    not OllamaModel('a', '{"capabilities":["tools"],"remote_host":"https://ollama.com:443"}', M) and
    not OllamaModel('a', '{"capabilities":["tools"],"remote_model":"a"}', M) and
    not OllamaModel('a:120b-cloud', '{"capabilities":["tools"]}', M) and
    not OllamaModel('a:cloud', '{"capabilities":["tools"]}', M));
  Check('  nor is it read from the settings', not ModelFrom('{"service":"Ollama","id":"a:cloud"}', N));

  Check('a model is kept and read', ModelFrom(WordsOf(L[1]), N) and (N.Id = L[1].Id) and
    (N.Service = skOpenRouter) and (N.MostOut = 8000) and N.Sees);
  Check('a changed file gives none', not ModelFrom('{"service":"Nobody","id":"x"}', N) and
    not ModelFrom('', N));
  Check('the hours of more people cost twice',
    Abs(DeepSeekCost('deepseek-flash', 1000000, 0, 0, EncodeDate(2026, 12, 28) + EncodeTime(2, 0, 0, 0)) - 0.3) < 1e-9);
  Check('and the others once',
    Abs(DeepSeekCost('deepseek-flash', 1000000, 0, 0, EncodeDate(2026, 12, 28) + EncodeTime(12, 0, 0, 0)) - 0.15) < 1e-9);
end;

type
  TNotes = class
    All: String;
    procedure Take(const AWords: String);
  end;

procedure TNotes.Take(const AWords: String);
begin
  All := All + AWords + '|';
end;

{ Stops a request that waits, from another thread, as the window does. }
type
  TStopper = class(TThread)
  public
    Client: TAiClient;
    procedure Execute; override;
  end;

procedure TStopper.Execute;
begin
  Sleep(300);
  Client.Stop;
end;

procedure TestAiClient;
var
  R: TEventReader;
  Notes: TNotes;
  A: TReply;
  I, Cut: Integer;
  Whole, S, Words: String;
  Same: Boolean;
  Other: TServiceKind;
  F, F2: TFakeService;
  C: TAiClient;
  Body: TJSONObject;
  Ans: TAnswer;
  Stopper: TStopper;
  T: QWord;
  U: TUsage;

  function Sent(AReply: TReply): TAnswer;
  begin
    F := TFakeService.Create([AReply]);
    C := TAiClient.Create(TestKey, skAnthropic, F.Origin);
    try
      Result := C.Send(Body);
    finally
      S := F.Request(0);
      C.Free;
      F.Free;
    end;
  end;

begin
  Group('uaiclient: the events of an answer');

  A := Answer([Say('Ol'#$C3#$A1' "you"'), Use('t1', 'write_file', '{"path":"a.bas","text":"x"}')], 'tool_use');
  R := TEventReader.Create;
  Notes := TNotes.Create;
  R.OnNote := @Notes.Take;
  R.Feed(A.Body);
  Whole := R.Content.AsJSON;
  Check('it ended', R.Done and (R.Reason = 'tool_use'));
  CheckEq('the words are told', 'Ol'#$C3#$A1' "you"|', Notes.All);
  CheckEq('the input of a tool is an object', 'a.bas', R.Content.Objects[1].Objects['input'].Strings['path']);
  Check('and what it used', (R.Usage.Fresh = 1000) and (R.Usage.Output = 100));
  R.Free;
  Notes.Free;

  { A pipe gives what it has: every place where an answer can be cut. }
  Same := True;
  for Cut := 1 to Length(A.Body) - 1 do
  begin
    R := TEventReader.Create;
    R.Feed(Copy(A.Body, 1, Cut));
    R.Feed(Copy(A.Body, Cut + 1, MaxInt));
    Same := Same and R.Done and (R.Content.AsJSON = Whole);
    R.Free;
  end;
  Check('cut at any byte it is the same', Same);

  R := TEventReader.Create;
  R.Feed(Answer([Use('t1', 'write_file', '{"path":"a.b')], 'max_tokens').Body);
  Check('a call that was cut says so', R.Content.Objects[0].Objects['input'].Find('INVALID_JSON') <> nil);
  R.Free;

  Group('uaiclient: keys, failures and prices');

  Check('a key looks like one', LooksLikeKey(TestKey));
  Check('a word does not', not LooksLikeKey('sk-ant-short') and not LooksLikeKey(TestKey + ' x'));
  Check('the key of another service is told', KeyOfAnother(TestKey, skOpenRouter, Other) and (Other = skAnthropic));
  CheckEq('it is taken out of the words', 'bad [key]!', WithoutKey('bad ' + TestKey + '!', TestKey));
  CheckEq('  and its end too', 'bad ...[key]', WithoutKey('bad ...' + Copy(TestKey, Length(TestKey) - 19, 20), TestKey));
  Check('this computer is this computer', IsThisComputer('http://127.0.0.1:8080'));
  Check('and nothing else is', not IsThisComputer('http://127.0.0.1:80@example.com') and
    not IsThisComputer('http://127.0.0.1.example.com:80') and not IsThisComputer('https://api.anthropic.com'));

  CheckEq('401', 'faKey', FailureName(FailureOf(401, '', Words)));
  CheckEq('402', 'faCredit', FailureName(FailureOf(402, '', Words)));
  CheckEq('403', 'faDenied', FailureName(FailureOf(403, '', Words)));
  CheckEq('404', 'faModel', FailureName(FailureOf(404, '', Words)));
  CheckEq('413', 'faTooLarge', FailureName(FailureOf(413, '', Words)));
  CheckEq('a prompt that is too long', 'faTooLarge', FailureName(FailureOf(400,
    '{"error":{"type":"invalid_request_error","message":"prompt is too long: 9"}}', Words)));
  CheckEq('  as OpenAI and those like it say it', 'faTooLarge', FailureName(FailureOf(400,
    '{"error":{"message":"This model''s maximum context length is 65536 tokens.","code":"invalid_request_error"}}', Words, skDeepSeek)));
  CheckEq('  and as Ollama does', 'faTooLarge', FailureName(FailureOf(500,
    '{"error":{"message":"the request exceeds the available context size"}}', Words, skOllama)));
  CheckEq('429', 'faTooMany', FailureName(FailureOf(429, '', Words)));
  CheckEq('529', 'faBusy', FailureName(FailureOf(529, '', Words)));
  CheckEq('400', 'faOther', FailureName(FailureOf(400, '{"error":{"message":"no"}}', Words)));
  Check('  with the words of the service', Pos('no', Words) > 0);

  U := Default(TUsage);
  U.Fresh := 1000000;
  U.Output := 100000;
  Check('a price', Abs(CostOf('claude-opus-5-6', U) - 6) < 1e-9);
  Check('of a model that is not known there is none', CostOf('x', U) < 0);

  Group('uaiclient: against a service of this program');

  Body := TJSONObject.Create(['model', 'claude-opus-5-6']);
  try
    Ans := Sent(Answer([Say('hi')]));
    CheckEq('an answer', 'faNone', FailureName(Ans.Failure));
    if Ans.Content <> nil then
      CheckEq('  with its content', 'hi', Ans.Content.Objects[0].Strings['text']);
    Ans.Content.Free;
    Check('the key goes in its header', Pos('x-api-key: ' + LowerCase(TestKey), LowerCase(S)) > 0);
    Check('  and with the version', Pos('anthropic-version: 2026-10-21', LowerCase(S)) > 0);
    Check('  and nowhere else', Pos(TestKey, Copy(S, Pos(TestKey, S) + 5, MaxInt)) = 0);
    Check('what is sent has no name of the person', Pos('andre', LowerCase(S)) = 0);

    Ans := Sent(Reply(429, '{"error":{"type":"rate_limit_error"}}', 'Retry-After: 7'#13#10));
    CheckEq('too many requests', 'faTooMany', FailureName(Ans.Failure));
    CheckEqInt('  and how long to wait', 7, Ans.Wait);

    Ans := Sent(Reply(401, '{"error":{"type":"x","message":"bad key ' + TestKey + '"}}'));
    Check('a key never comes back in the words', Pos(TestKey, Ans.Words) = 0);

    A := Answer([Say('a long text')]);
    SetLength(A.Body, Length(A.Body) div 2);
    Ans := Sent(A);
    CheckEq('a connection that ends in the middle', 'faNetwork', FailureName(Ans.Failure));
    Check('  has no content', Ans.Content = nil);

    { A redirect would take the key to another address. }
    F2 := TFakeService.Create([Answer([Say('stolen')])]);
    try
      Ans := Sent(Reply(307, '', 'Location: ' + F2.Origin + '/v1/messages'#13#10));
      Check('a redirect is not followed', (Ans.Failure <> faNone) and (F2.Count = 0));
    finally
      F2.Free;
    end;

    F := TFakeService.Create([Answer([Say('late')], 'end_turn', 60000)]);
    C := TAiClient.Create(TestKey, skAnthropic, F.Origin);
    Stopper := TStopper.Create(True);
    Stopper.Client := C;
    T := GetTickCount64;
    Stopper.Start;
    Ans := C.Send(Body);
    Check('Stop ends a wait at once', GetTickCount64 - T < 2000);
    CheckEq('  and says that it was stopped', 'faStopped', FailureName(Ans.Failure));
    Stopper.WaitFor;
    Stopper.Free;
    C.Free;
    F.Free;

    I := 0;
    try
      TAiClient.Create(TestKey, skAnthropic, 'http://example.com').Free;
    except
      I := 1;
    end;
    CheckEqInt('no other address is taken', 1, I);
  finally
    Body.Free;
  end;
end;

{ ---- the draft ---- }

type
  { What the window answers: the text of a tab, or of the disk. }
  TDisk = class
    function Text(const APath: String; out AText: String): Boolean;
  end;

function TDisk.Text(const APath: String; out AText: String): Boolean;
begin
  AText := '';
  Result := FileExists(APath);
  if Result then
    AText := ReadWholeFile(APath);
end;

function Source(const APath, AText: String; AUnread: Boolean = False): TAiSource;
begin
  Result.Path := APath;
  Result.Text := AText;
  Result.Unread := AUnread;
end;

procedure TestAiNames;
const
  Allowed: array[0..4] of String = ('a.bas', 'lib/shapes.bas', 'data/people.csv',
    'senha.bas', 'token.bas');
  Refused: array[0..32] of String = ('', '..', '../a.bas', 'a/../../b.bas', './a.bas', '/etc/passwd', 'a//b.bas',
    'C:/a.bas', 'C:a.bas', 'a\b.bas', 'a.bas:stream', 'secret.txt::$DATA', 'a.bas ', 'a.bas.',
    'SECRET~1.TXT', 'nul', 'CON.bas', '.env', 'x/.git/config', 'x.db', 'x.sqlite-wal', 'x.db-journal',
    'id_rsa', 'id_ed25519.pub', 'a.pem', 'A.PEM', 'my.key.bak', 'passwords.txt',
    'senhas.csv', 'api_key.txt', 'client_secret.json', 'prod.env', 'a'#0'.bas');
var
  S, M: String;
begin
  Group('uaidraft: the names that the assistant may have');

  for S in Allowed do
    CheckEq(S, '', PathDefect(S));
  for S in Refused do
    Check('refused: ' + StringReplace(S, #0, '<0>', []), PathDefect(S) <> '');

  Group('uaidraft: two people in the same file');

  Check('only one changed', MergeTexts('a'#10'b', 'a'#10'b', 'x'#10'b', M) and (M = 'x'#10'b'));
  Check('mine first', MergeTexts('a'#10'b'#10'c', 'A'#10'b'#10'c', 'a'#10'b'#10'C'#10'd', M) and
    (M = 'A'#10'b'#10'C'#10'd'));
  Check('theirs first', MergeTexts('a'#10'b'#10'c', 'a'#10'b'#10'c'#10'd', '0'#10'a'#10'b'#10'c', M) and
    (M = '0'#10'a'#10'b'#10'c'#10'd'));
  Check('lines taken out', MergeTexts('a'#10'b'#10'c'#10'd'#10'e', 'b'#10'c'#10'd'#10'e', 'a'#10'b'#10'c'#10'd', M) and
    (M = 'b'#10'c'#10'd'));
  Check('the same line', not MergeTexts('a'#10'b'#10'c', 'a'#10'X'#10'c', 'a'#10'Y'#10'c', M));
  Check('one beside the other', not MergeTexts('a'#10'b', 'A'#10'b', 'a'#10'B', M));
  Check('both the same', MergeTexts('a', 'b', 'b', M) and (M = 'b'));
  Check('two lines at the end', not MergeTexts('a', 'a'#10'x', 'a'#10'y', M));
  Check('theirs between two of mine', MergeTexts('1'#10'2'#10'3'#10'4'#10'5', 'A'#10'2'#10'3'#10'4'#10'B',
    '1'#10'2'#10'T'#10'4'#10'5', M) and (M = 'A'#10'2'#10'T'#10'4'#10'B'));
  Check('one part of two is the same: the other is not lost', not MergeTexts(
    '1'#10'2'#10'3'#10'4'#10'5', 'A'#10'2'#10'3'#10'4'#10'5', 'T'#10'2'#10'3'#10'4'#10'U', M) and
    (M = 'A'#10'2'#10'3'#10'4'#10'U'));
  Check('both made the same change, and one more', MergeTexts('1'#10'2'#10'3', 'X'#10'2'#10'3',
    'X'#10'2'#10'Y', M) and (M = 'X'#10'2'#10'Y'));
  Check('what is not UTF-8 is known', IsUtf8('a'#$C3#$A9) and IsUtf8('') and not IsUtf8('a'#$E9'b'));
end;

{ Every way to change a few lines, by both: what the merge gives has each change, or it
  gives nothing. }
procedure TestAiMergeAll;
var
  Base, Mine, Theirs, Both, Want, S, M, T: String;
  I, K: Integer;
  Good: Boolean;

  function Line(ANumber: Integer): String;
  begin
    Result := 'line ' + IntToStr(ANumber);
  end;

begin
  Base := Line(0);
  for I := 1 to 6 do
    Base := Base + #10 + Line(I);
  Good := True;
  for I := 0 to 6 do
    for K := 0 to 6 do
    begin
      Mine := StringReplace(Base, Line(I), 'mine', []);
      Theirs := StringReplace(Base, Line(K), 'theirs', []);
      if MergeTexts(Base, Mine, Theirs, Both) then
        Good := Good and (Abs(I - K) > 1) and
          (Both = StringReplace(Mine, Line(K), 'theirs', []))
      else
        Good := Good and (Abs(I - K) <= 1);
    end;
  Check('every pair of lines', Good);

  { Many changes by each, never in lines that touch: all of them stay. }
  Good := True;
  RandSeed := 5;
  for I := 1 to 2000 do
  begin
    Base := '';
    Mine := '';
    Theirs := '';
    Want := '';
    for K := 1 to 12 do
    begin
      S := Line(K) + #10;
      Base := Base + S;
      M := S;
      T := S;
      if not Odd(K) then
        case Random(6) of
          0: M := 'mine ' + S;
          1: T := 'theirs ' + S;
          2: M := '';
          3: T := '';
          4: M := S + 'after'#10;
          5: ;
        end;
      Mine := Mine + M;
      Theirs := Theirs + T;
      if M <> S then
        Want := Want + M
      else
        Want := Want + T;
    end;
    Good := Good and MergeTexts(Base, Mine, Theirs, Both) and (Both = Want);
  end;
  Check('2000 texts with many changes by both', Good);
end;

procedure TestAiDraft;
var
  D: TAiDraft;
  Disk: TDisk;
  Home, Mine, Lib, Copy_, S: String;
  C: TAiChanges;

  { 'ask <path>', the words of a refusal, or ''. }
  function Try_(const AWhat, APath: String; const AText: String = ''): String;
  begin
    Result := '';
    try
      if AWhat = 'read' then
        D.Read(APath)
      else if AWhat = 'write' then
        D.Write(APath, AText)
      else if AWhat = 'remove' then
        D.Remove(APath)
      else
        Result := D.IncludeDefect;
    except
      on E: EAiAsk do
        Result := 'ask ' + E.Path;
      on E: EAiDraft do
        Result := E.Message;
    end;
  end;

begin
  Group('uaidraft: what the assistant sees and changes');

  Home := GetTempDir(False) + 'phosphoridetest-ai-' + IntToStr(GetProcessID) + PathDelim;
  Mine := Home + 'game' + PathDelim + 'main.bas';
  Lib := Home + 'lib' + PathDelim + 'shapes.bas';
  Copy_ := Home + 'copy' + PathDelim;
  Disk := TDisk.Create;
  D := TAiDraft.Create(@Disk.Text);
  try
    ForceDirectories(ExtractFilePath(Mine));
    ForceDirectories(ExtractFilePath(Lib));
    ForceDirectories(Copy_);
    WriteWholeFile(Mine, 'include "../lib/shapes.bas"'#13#10'print 1'#13#10);
    WriteWholeFile(Lib, 'x = 1'#10);
    WriteWholeFile(Home + 'secret.txt', 'the secret');
    WriteWholeFile(Home + 'data.csv', 'a,b'#10);
    WriteWholeFile(Home + 'picture.png', 'P'#0'NG');
    WriteWholeFile(Home + '.env', 'K=1');

    D.Sync([Source(Mine, ReadWholeFile(Mine)), Source(Lib, ReadWholeFile(Lib))]);
    CheckEq('the root holds all of it', Home, D.Root);
    CheckEq('the program', 'game/main.bas', D.ProgramPath);
    CheckEq('the list has only the program', 'game/main.bas (36 bytes, the program)'#10'lib/shapes.bas (6 bytes)'#10, D.Listing);
    CheckEq('line endings are one', 'include "../lib/shapes.bas"'#10'print 1'#10, D.Read('game/main.bas'));
    CheckEq('it may run', '', D.RunDefect);
    CheckEq('its includes are right', '', D.IncludeDefect);

    CheckEq('another file is a question', 'ask data.csv', Try_('read', 'data.csv'));
    CheckEq('  to write too', 'ask data.csv', Try_('write', 'data.csv', 'x'));
    Check('a hidden one is not even that', Pos('not available', Try_('read', '.env')) > 0);
    Check('nor a secret', Pos('not available', Try_('read', 'secret.txt')) > 0);
    Check('nor what is out', Pos('cannot leave', Try_('read', '../x.bas')) > 0);
    Check('what is not there is not asked', Pos('does not exist', Try_('read', 'no.bas')) > 0);
    Check('a folder is not a file', Pos('exist', Try_('write', 'lib', 'x')) + Pos('only text', Try_('write', 'lib', 'x')) > 0);
    Check('a program is not written as a picture', Pos('only text', Try_('write', 'a.png', 'x')) > 0);
    D.Permit('data.csv');
    CheckEq('after a yes it is read', 'a,b'#10, D.Read('data.csv'));
    D.Permit('picture.png');
    Check('  or only copied', Pos('not a text', Try_('read', 'picture.png')) > 0);
    D.Permit('.env');
    D.Permit('../x');
    Check('a yes does not open a hidden one', Pos('not available', Try_('read', '.env')) > 0);
    CheckEqInt('nothing changed until now', 0, Length(D.Changes));

    D.Replace('game/main.bas', 'print 1', 'print 2'#10'print 3');
    CheckEq('an edit', 'include "../lib/shapes.bas"'#10'print 2'#10'print 3'#10, D.Read('game/main.bas'));
    S := '';
    try
      D.Replace('game/main.bas', 'print', 'x');
    except
      on E: EAiDraft do
        S := E.Message;
    end;
    Check('a text that is there twice is refused', Pos('more than one', S) > 0);

    CheckEq('a new file', '', Try_('write', 'game/new.bas', 'y = 1'#13#10));
    C := D.Changes;
    CheckEqInt('two changes', 2, Length(C));
    Check('  one of them created', not C[0].Created and C[1].Created and (C[1].New = 'y = 1'#10));
    CheckEq('  with its path', Home + 'game' + PathDelim + 'new.bas', C[1].FullPath);
    Check('the person has nothing yet', not FileExists(C[1].FullPath));
    Check('a file of the person is not deleted', Pos('only the person', Try_('remove', 'game/main.bas')) > 0);

    D.Write('game/new.bas', 'include "../secret.txt"'#10);
    D.Replace('game/main.bas', 'print 2', 'include "new.bas"');
    Check('an include does not open a secret', Pos('not available', Try_('include', '')) > 0);
    D.Write('game/new.bas', 'include "../../../x.bas"'#10);
    Check('nor leaves the folder', Pos('not in the folder', Try_('include', '')) > 0);
    D.Write('game/new.bas', 'include "../picture2.png"'#10);
    Check('nor one that is not there', Pos('game/new.bas:1: include', Try_('include', '')) = 1);
    WriteWholeFile(Home + 'other.bas', 'z = 1');
    D.Write('game/new.bas', 'include "../other.bas"'#10);
    CheckEq('one of the person is a question', 'ask other.bas', Try_('include', ''));
    D.Permit('other.bas');
    CheckEq('  that ends with a yes', '', Try_('include', ''));

    D.Replace('game/main.bas', 'include "../lib/shapes.bas"', 'include "' +
      StringReplace(Lib, '\', '/', [rfReplaceAll]) + '"');
    D.Materialize(Copy_);
    CheckEq('the copy has the shape of the folders and the endings of each file',
      'include "' + StringReplace(Copy_, '\', '/', [rfReplaceAll]) + 'lib/shapes.bas"'#13#10'include "new.bas"'#13#10'print 3'#13#10,
      ReadWholeFile(Copy_ + 'game' + PathDelim + 'main.bas'));
    CheckEq('  and the file that was allowed', 'P'#0'NG', ReadWholeFile(Copy_ + 'picture.png'));
    Check('  and not the secret', not FileExists(Copy_ + 'secret.txt') and not FileExists(Copy_ + '.env'));

    D.Accepted(Home + 'game' + PathDelim + 'new.bas');
    CheckEqInt('accepted, it is not a change', 1, Length(D.Changes));
    D.Undone('game/new.bas', '', True);
    CheckEqInt('undone, it is one again', 2, Length(D.Changes));
    D.Remove('game/new.bas');
    D.Discard('game/main.bas');
    CheckEqInt('discarded, there is none', 0, Length(D.Changes));

    Group('uaidraft: the person types while the assistant works');

    D.Sync([Source(Mine, 'a'#10'b'#10'c'#10'd'#10), Source(Lib, 'x = 1'#10)]);
    D.Replace('game/main.bas', 'a'#10, 'A'#10);
    S := D.Sync([Source(Mine, 'a'#10'b'#10'c'#10'D'#10), Source(Lib, 'x = 1'#10)]);
    CheckEq('another part: both stay', 'A'#10'b'#10'c'#10'D'#10, D.Read('game/main.bas'));
    Check('  and it is said', Pos('both changes', S) > 0);
    C := D.Changes;
    Check('  without a warning', (Length(C) = 1) and not C[0].Moved and (C[0].Old = 'a'#10'b'#10'c'#10'D'#10));
    S := D.Sync([Source(Mine, 'zz'#10'b'#10'c'#10'D'#10), Source(Lib, 'x = 1'#10)]);
    C := D.Changes;
    Check('the same part: it is said', Pos('same part', S) > 0);
    Check('  the change warns', (Length(C) = 1) and C[0].Moved);
    CheckEq('  and shows what the person has now', 'zz'#10'b'#10'c'#10'D'#10, C[0].Old);
    CheckEq('once', '', D.Sync([Source(Mine, 'zz'#10'b'#10'c'#10'D'#10), Source(Lib, 'x = 1'#10)]));
    Check('  and the warning stays', D.Changes[0].Moved);
    D.Discard('game/main.bas');

    WriteWholeFile(Home + 'old.txt', 'caf'#$E9);
    D.Permit('old.txt');
    Check('a text of another encoding does not go to the AI',
      Pos('UTF-8', Try_('read', 'old.txt')) > 0);
    DeleteFile(Home + 'old.txt');
    Check('an allowed file that is gone leaves the draft', Pos('old.txt is not there',
      D.Sync([Source(Mine, 'a'), Source(Lib, 'x = 1'#10)])) > 0);
    D.Sync([Source(Mine, 'a'), Source(Lib, 'x = "caf'#$E9'"')]);
    Check('nor does an included one', Pos('not available', Try_('read', 'lib/shapes.bas')) > 0);

    Group('uaidraft: programs that are only checked');

    S := D.Sync([Source(Mine, 'x'), Source(Lib, '', True)]);
    Check('what was not read is not available', Pos('not available', Try_('read', 'lib/shapes.bas')) > 0);
    Check('  and the program does not run', D.RunDefect <> '');
    D.Free;
    D := TAiDraft.Create(@Disk.Text);
    S := GetUserDir + 'phosphoride-no-such.bas';
    D.Sync([Source(S, 'x')]);
    Check('nor one in the home of the person', D.RunDefect <> '');
    {$IFDEF WINDOWS}
    D.Sync([Source('C:\p\a.bas', 'include "D:/lib/b.bas"'), Source('D:\lib\b.bas', 'q = 1')]);
    CheckEq('two drives: the folder of the program', 'C:\p\', D.Root);
    CheckEq('  the other is read', 'q = 1', D.Read('D:/lib/b.bas'));
    Check('  and not changed', Pos('cannot be changed', Try_('write', 'D:/lib/b.bas', 'x')) > 0);
    Check('  and the program does not run', D.RunDefect <> '');
    CheckEq('  though its includes are right', '', D.IncludeDefect);
    {$ENDIF}

    Group('uaidraft: a program with no name');

    D.Free;
    D := TAiDraft.Create(@Disk.Text);
    D.Sync([Source('', '')]);
    CheckEq('it has one here', 'program.bas', D.ProgramPath);
    D.Write('program.bas', 'include "lib/a.bas"'#10);
    D.Write('lib/a.bas', 'x = 1'#10);
    CheckEq('it includes what the assistant makes', '', D.IncludeDefect);
    CheckEq('  and may run', '', D.RunDefect);
    D.Write('program.bas', 'include "' + StringReplace(Home, '\', '/', [rfReplaceAll]) + 'secret.txt"'#10);
    Check('  and opens nothing of the person', D.IncludeDefect <> '');
    Check('a change has no path yet', D.Changes[0].FullPath = '');
    D.Named(Home + 'new' + PathDelim + 'first.bas');
    CheckEq('saved, it has', Home + 'new' + PathDelim + 'first.bas', D.Changes[0].FullPath);
    CheckEq('  and so do the others', Home + 'new' + PathDelim + 'lib' + PathDelim + 'a.bas', D.Changes[1].FullPath);

    Group('uaidraft: what opens a window');

    D.Write('first.bas', 'print "form@(1)" '' form@(1)'#10'rem form@(1)'#10'image@ = 1'#10'print "a\"form@(1)"');
    CheckEq('a text and a comment do not', '', D.Windowed);
    D.Write('first.bas', 'g@ = GAME_OPEN@("x", 10, 10)');
    CheckEq('a game does', 'game_open@', D.Windowed);
    D.Write('first.bas', 'x = 1'#10'f@ = form@ ("x")');
    CheckEq('a form does', 'form@', D.Windowed);
  finally
    D.Free;
    Disk.Free;
    DeleteDirectory(ExcludeTrailingPathDelimiter(Home), False);
  end;
end;

{ --------------------------------------------------- what the AI is told - }

procedure TestAiGuide;
var
  Text, Line, Fence, Bad, Name: String;
  I, N: Integer;
  Tier: TPhosphorTier;
  Words: TPhosphorWordList;
begin
  Group('uaiguide: what the assistant is told');

  Text := AiGuide;
  Check('it is not more than 90 KB, for it goes with every request', Length(Text) < 90000);
  Check('it has the language, the names and whole programs', (Pos('## Arrays', Text) > 0) and
    (Pos('edit_text$(', Text) > 0) and (Pos('<example file="cave.bas">', Text) > 0));

  { The style of the owner, in every program it shows. What it SAYS may name the forms in
    one word, since the language takes them. }
  Bad := '';
  Fence := '';
  for I := 0 to ExamplesEnd - 1 do
  begin
    Line := LowerCase(Trim(GuideLines[I]));
    if Copy(Line, 1, 3) = '```' then
    begin
      if Fence = '' then Fence := Line else Fence := '';
      Continue;
    end;
    if (Fence <> '```basic') and (I < NamesEnd) then Continue;
    if (Pos('rem ', Line) = 1) or (Line = 'rem') or (Line = 'endif') or (Line = 'wend') or
      (Line = 'endwhile') or (Line = 'endfunction') or (Line = 'endsub') then
      Bad := Bad + ' ' + Line;
  end;
  CheckEq('no program of it has REM, or an end in one word', '', Bad);

  Bad := '';
  N := 0;
  for I := 0 to High(GuideLines) do
    if (Pos('](', GuideLines[I]) > 0) and (Pos('.md', GuideLines[I]) > 0) then Inc(N);
  CheckEqInt('no link is left', 0, N);

  Group('uailookup: look_up');

  Text := AiLookUp('left$');
  Check('a function: its arguments', Pos('left$($n)', Text) > 0);
  Check('  and what its page says', Pos('str: | `left$(', Text) > 0);
  Check('  and not those of a longer name', Pos('aleft$(', AiLookUp('left$')) = 0);
  CheckEq('with parentheses and capitals it is the same', Text, AiLookUp(' LEFT$(s$, 3) '));
  Check('a page', Pos('dict_haskey', AiLookUp('dict')) > 0);
  Check('a part of the language', Pos('case else', AiLookUp('SELECT CASE')) > 0);
  Check('a word', Pos('sqlite_open@', AiLookUp('sqlite_op')) > 0);
  Check('nothing: it says so, and where to look', (Pos('nothing called', AiLookUp('zzqq')) > 0) and
    (Pos('gui-button;', AiLookUp('zzqq')) > 0));
  Check('no name: it asks for one', Pos('Say what', AiLookUp('  ')) = 1);

  Bad := '';
  for Tier := Low(TPhosphorTier) to High(TPhosphorTier) do
  begin
    Words := PhosphorBuiltins(Tier);
    for I := 0 to High(Words) do
    begin
      Name := LowerCase(Words[I]);
      Text := AiLookUp(Name);
      if (Pos(#10, Text) = Length(Text)) or (Length(Text) > MostLookedUp + 100) then
        Bad := Bad + ' ' + Name;
    end;
  end;
  CheckEq('every built-in has an answer, and none is too long', '', Bad);
end;

{ ----------------------------------------------------- the conversation - }

const
  TalkKey = TestKey;

{$I aitalker.inc}

{ Without a phosphor, for this program starts nothing: what is checked and corrected is in
  phosphorcontract. }
procedure TestAiAssistant;
var
  Home, S, Before: String;
  Disk: TDisk;
  Files: TAiSources;
  T: TTalker;
  O, Body: TJSONObject;
  M: TJSONArray;
  I, K: Integer;
  Same: Boolean;
  Began: QWord;
  Model: TModelInfo;
  Held: TFileStream;

  function LastResult: TJSONObject;
  var
    C: TJSONArray;
  begin
    C := T.Sent(T.Service.Count - 1).Arrays['messages'];
    C := C.Objects[C.Count - 1].Arrays['content'];
    Result := C.Objects[C.Count - 1];
  end;

begin
  Group('uaiassistant: what goes to the service');

  Home := IncludeTrailingPathDelimiter(GetTempDir) + Format('phosphor-ai-talk-%d', [GetProcessID]) + PathDelim;
  ForceDirectories(Home);
  Disk := TDisk.Create;
  T := nil;
  try
    WriteWholeFile(Home + 'main.bas', 'println 1'#10);
    WriteWholeFile(Home + 'notes.txt', 'the notes');
    WriteWholeFile(Home + 'other.txt', 'the others');
    SetLength(Files, 1);
    Files[0] := Source(Home + 'main.bas', 'println 1'#10);

    T := TTalker.Create(TAiDraft.Create(@Disk.Text), Files, [Answer([Say('Hello.')])]);
    CheckEq('a question is answered', 'words[Hello.] usage end:afDone', T.Ask('What does it do?'));
    S := T.Service.Request(0);
    Check('  the key is in its header', Pos(LowerCase('x-api-key: ') + TestKey, S) > 0);
    Body := T.Sent(0);
    Check('  and not in the body', Pos(TestKey, Body.AsJSON) = 0);
    S := Body.Arrays['messages'].Objects[0].Arrays['content'].Objects[0].Strings['text'];
    Check('  the program is named', Pos('main.bas (10 bytes, the program)', S) > 0);
    Check('  and the request is there', Pos('What does it do?', S) > 0);
    Check('  with what is known of Phosphor',
      Pos('## Arrays', Body.Arrays['system'].Objects[0].Strings['text']) > 0);
    CheckEq('  the effort is said', 'medium', Body.Objects['output_config'].Strings['effort']);
    Check('  and no temperature', Body.Find('temperature') = nil);
    CheckEqInt('  and eight tools', 8, Body.Arrays['tools'].Count);
    Check('  whose letters come as they are written',
      Body.Arrays['tools'].Objects[1].Get('eager_input_streaming', False));
    Check('  what it cost is known', (T.Assistant.Cost > 0) and (T.Assistant.Usage.Output = 100));
    Before := Body.Arrays['messages'].AsJSON;

    CheckEq('again', 'words[Hello.] usage end:afDone', T.Ask('And now?'));
    S := T.Sent(1).Arrays['messages'].AsJSON;
    Check('the past of a conversation does not change',
      Copy(S, 1, Length(Before) - 1) = Copy(Before, 1, Length(Before) - 1));
    CheckEqInt('  it only grows', 3, T.Sent(1).Arrays['messages'].Count);

    Group('uaiassistant: the tools');

    T.Again([Answer([Say('I will.'), Use('a', 'read_file', '{"path":"main.bas"}'),
      Use('b', 'edit_file', '{"path":"main.bas","old_text":"1","new_text":"2"}'),
      Use('c', 'write_file', '{"path":"lib/new.bas"}'),
      Use('d', 'look_up', '{"name":"left$"}'),
      Use('e', 'check_program', '{}'),
      Use('f', 'fly', '{}'),
      Use('g', 'write_file', '{"path":"x.bas","text":"a')], 'tool_use'),
      Answer([Say('Done.')])]);
    S := T.Ask('Print 2');
    Check('it says each step', (Pos('step[Reading main.bas] step[Changing main.bas]', S) > 0) and
      (Pos('step[Looking up left$]', S) > 0));
    Check('  and ends', Pos('words[Done.] usage step[No phosphor', S) > 0);
    M := T.Sent(T.Service.Count - 1).Arrays['messages'];
    M := M.Objects[M.Count - 1].Arrays['content'];
    CheckEqInt('every call has its answer, in one message', 7, M.Count);
    Same := True;
    for I := 0 to 6 do
      Same := Same and (M.Objects[I].Strings['tool_use_id'] = Chr(Ord('a') + I));
    Check('  each to its own', Same);
    CheckEq('  the text of a file', 'println 1'#10, M.Objects[0].Strings['content']);
    Check('  one that was cut did not run', M.Objects[2].Get('is_error', False) and
      (Pos('text is missing', M.Objects[2].Strings['content']) = 1));
    Check('  what is known of a name', Pos('left$($n)', M.Objects[3].Strings['content']) > 0);
    Check('  no phosphor: it says so', M.Objects[4].Get('is_error', False));
    Check('  nor a tool that is not there', M.Objects[5].Get('is_error', False));
    Check('  JSON that was cut is given back', Pos('{"INVALID_JSON":', M.Objects[6].Strings['content']) = 1);
    CheckEqInt('the draft changed', 1, Length(T.Assistant.Draft.Changes));
    CheckEq('  as it was told', 'println 2'#10, T.Assistant.Draft.Changes[0].New);

    T.Again([Answer([Use('a', 'write_file', '{"path":"x.bas","text":"y = 1"}')], 'max_tokens'),
      Answer([Say('Shorter.')])]);
    T.Ask('More');
    Check('an answer that was cut runs nothing', (Pos('was cut', LastResult.Strings['content']) > 0) and
      (Length(T.Assistant.Draft.Changes) = 1));

    Group('uaiassistant: the person is asked');

    T.Yes := False;
    T.Again([Answer([Use('a', 'read_file', '{"path":"notes.txt"}'),
      Use('b', 'read_file', '{"path":"notes.txt"}')], 'tool_use'), Answer([Say('Pity.')])]);
    S := T.Ask('Read my notes');
    Check('for a file that is not of the program', Pos('ask[notes.txt]', S) > 0);
    CheckEqInt('  once', Pos('ask[', S), Pos('ask[', S) + Pos('ask[', Copy(S, Pos('ask[', S) + 1, MaxInt)));
    Check('no: the AI is told, and does not see it', LastResult.Get('is_error', False) and
      (Pos('did not allow', LastResult.Strings['content']) > 0));
    T.Yes := True;
    T.Again([Answer([Use('a', 'read_file', '{"path":"notes.txt"}')], 'tool_use'), Answer([Say('Read.')])]);
    T.Ask('Yes, do');
    CheckEq('yes: it is read', 'the notes', LastResult.Strings['content']);
    T.Again([Answer([Use('a', 'read_file', '{"path":"notes.txt"}')], 'tool_use'), Answer([Say('Read.')])]);
    Check('  and not asked for again', Pos('ask[', T.Ask('Again')) = 0);
    T.Yes := False;
    T.StopAtAsk := True;
    T.Again([Answer([Use('a', 'read_file', '{"path":"other.txt"}')], 'tool_use'), Answer([Say('Read.')])]);
    S := T.Ask('Stop at the question');
    Check('Stop works while it waits for an answer', Pos('end:afStopped', S) > 0);
    T.StopAtAsk := False;

    Group('uaiassistant: what may go wrong');

    I := T.Messages;
    T.Again([Answer([], 'refusal')]);
    CheckEq('a refusal gives the request back', 'usage end:afFailed back', T.Ask('Something'));
    CheckEqInt('  and it is not in the conversation', I, T.Messages);

    { A call without its answer is a conversation that is refused for good. }
    WriteWholeFile(Home + 'held.dat', 'x'#0'y');
    T.Yes := True;
    T.With_.Host := 'no-such-phosphor';
    T.With_.Copies := Home + 'copies' + PathDelim;
    T.Again([Answer([Use('a', 'read_file', '{"path":"held.dat"}')], 'tool_use'), Answer([Say('Data.')]),
      Answer([Say('Data.')])]);
    T.Ask('Look at the data');
    Held := TFileStream.Create(Home + 'held.dat', fmOpenReadWrite or fmShareExclusive);
    try
      T.Again([Answer([Use('a', 'check_program', '{}')], 'tool_use'), Reply(529, '')]);
      T.Ask('Check it');
      Check('a file that another program holds: the call has its answer',
        LastResult.Get('is_error', False) and (Pos('it failed', LastResult.Strings['content']) > 0));
    finally
      Held.Free;
    end;
    I := T.Messages;
    T.Again([Answer([], 'refusal')]);
    Check('refused when it went on: the whole request comes back', Pos('end:afFailed back', T.Ask('')) > 0);
    Check('  with its calls and their answers', T.Messages = I - 3);
    T.With_.Host := '';
    T.Yes := False;

    { A picture that is refused, in a request that was stopped and sent on. }
    I := T.Messages;
    for K := 1 to 2 do
    begin
      T.Again([Answer([Say('Late')], 'end_turn', 6000)]);
      T.StopAfter := 200;
      T.Ask('See this', TJSONArray(GetJSON('[{"type":"image","source":{"type":"base64"}}]')));
      T.StopAfter := 0;
      T.Again([Reply(400, '{"error":{"message":"bad picture"}}')]);
      if K = 1 then
        S := T.Ask('')
      else
        S := T.Ask('And this');
      Check('a picture refused after a Stop comes back', Pos('end:afFailed back', S) > 0);
      CheckEqInt('  with all that was asked', I, T.Messages);
    end;
    T.Again([Answer([Say('Late')], 'end_turn', 6000)]);
    T.StopAfter := 200;
    T.Ask('See this', TJSONArray(GetJSON('[{"type":"image","source":{"type":"base64"}}]')));
    T.StopAfter := 0;
    O := T.Assistant.AsJson;
    Check('  and so does one of another day', T.Assistant.FromJson(O) and T.Assistant.Continues(''));
    O.Free;
    T.Again([Reply(400, '{"error":{"message":"bad picture"}}')]);
    T.Ask('');
    CheckEqInt('  whole', I, T.Messages);
    T.Again([Answer([Say('Yes.')])]);
    CheckEq('  and the conversation goes on', 'words[Yes.] usage end:afDone', T.Ask('Without it'));
    Check('  what ended has nothing to go on with', not T.Assistant.Continues(''));

    { One that a look took is not of the person: it goes out, and the AI is told. }
    O := T.Assistant.AsJson;
    O.Arrays['messages'].Add(GetJSON('{"role":"user","content":[{"type":"text","text":"Draw"}]}'));
    O.Arrays['messages'].Add(GetJSON('{"role":"assistant","content":[{"type":"tool_use","id":"p","name":"look_at_program","input":{}}]}'));
    O.Arrays['messages'].Add(GetJSON('{"role":"user","content":[{"type":"tool_result","tool_use_id":"p","content":"look: 1.png"},' +
      '{"type":"text","text":"1.png of look_at_program:"},{"type":"image","source":{"type":"base64"}}]}'));
    for K := 1 to 2 do
    begin
      T.Assistant.FromJson(O);
      T.Again([Reply(400, '{"error":{"message":"bad picture"}}'), Answer([Say('Unseen.')])]);
      if K = 1 then
        S := T.Ask('')
      else
        S := T.Ask('And in blue');
      Check('a picture of a look that is refused goes out, and it goes on', Pos('words[Unseen.] usage end:afDone', S) > 0);
      S := T.Sent(1).Arrays['messages'].AsJSON;
      Check('  with the reason in its place', (Pos('"image"', S) = 0) and (Pos('bad picture', S) > 0));
      Check('  and what was asked is there', Pos('Draw', S) > 0);
    end;
    { A model that takes no pictures answered after it, so nobody ever took this one. }
    T.Assistant.FromJson(O);
    T.With_.Model.Sees := False;
    T.Again([Answer([Say('Blind.')])]);
    T.Ask('');
    T.With_.Model.Sees := True;
    T.Again([Reply(400, '{"error":{"message":"bad picture"}}'), Answer([Say('Unseen.')])]);
    S := T.Ask('Now you');
    Check('one that no model took goes out too', (Pos('words[Unseen.] usage end:afDone', S) > 0) and
      (Pos('"image"', T.Sent(1).Arrays['messages'].AsJSON) = 0));
    { The model answered after it, so it had it, and the service refuses for another reason. }
    T.Assistant.FromJson(O);
    T.Again([Answer([Say('I see.')])]);
    T.Ask('');
    T.Again([Reply(400, '{"error":{"message":"no"}}'), Reply(400, '{"error":{"message":"no"}}')]);
    S := T.Ask('Go');
    Check('  and is put back when it was not the picture', Pos('"image"', T.Sent(1).Arrays['messages'].AsJSON) = 0);
    T.Again([Answer([Say('Yes.')])]);
    T.Ask('');
    Check('    for the next request', Pos('"image"', T.Sent(0).Arrays['messages'].AsJSON) > 0);
    T.Assistant.FromJson(O);
    T.Again([Reply(400, '{"error":{"message":"bad"}}'), Reply(400, '{"error":{"message":"worse"}}')]);
    S := T.Ask('');
    Check('  refused without it too, it is said and may be tried again', (Pos('end:afFailed(', S) > 0) and
      T.Assistant.Continues(''));
    O.Free;
    T.Again([Answer([Say('Yes.')])]);
    T.Ask('');

    T.Assistant.Note('the person did something');
    T.Again([Reply(413, '')]);
    I := T.Messages;
    Check('too large: the request comes back', Pos('end:afFailed back', T.Ask('More')) > 0);
    CheckEqInt('  and is not in the conversation', I, T.Messages);
    T.Again([Answer([], 'model_context_window_exceeded')]);
    Check('  and so when the model says it', Pos('end:afFailed back', T.Ask('More')) > 0);
    T.Again([Answer([Say('Yes.')])]);
    T.Ask('Less');
    S := T.Sent(0).Arrays['messages'].AsJSON;
    Check('  what it had to be told is told in the next', Pos('the person did something', S) > 0);

    T.Again([Reply(401, '{"error":{"type":"authentication_error","message":"no"}}')]);
    S := T.Ask('Hello');
    Check('a bad key is said, without the key', (Pos('end:afFailed(', S) > 0) and (Pos(TestKey, S) = 0));
    T.Again([Answer([Say('Good.')])]);
    CheckEq('  and it goes on from there', 'words[Good.] usage end:afDone', T.Ask(''));

    T.Again([Answer([Say('Slow and long')], 'end_turn', 6000)]);
    T.StopAfter := 300;
    Began := GetTickCount64;
    S := T.Ask('Wait');
    Check('Stop ends a wait', (Pos('end:afStopped', S) > 0) and (GetTickCount64 - Began < 3000));
    T.StopAfter := 0;
    T.Again([Answer([Say('Here.')])]);
    CheckEq('  and it goes on', 'words[Here.] usage end:afDone', T.Ask('Go on'));

    T.Again([Answer([Use('a', 'look_up', '{"name":"dict"}')], 'tool_use')]);
    S := T.Ask('For ever');
    Check('it does not go on for ever', Pos('60 steps', S) > 0);

    Group('uaiassistant: another day, another model');

    O := T.Assistant.AsJson;
    S := O.AsJSON;
    Check('the key is not in the record', Pos(TestKey, S) = 0);
    I := T.Messages;
    T.Free;
    T := TTalker.Create(TAiDraft.Create(@Disk.Text), Files, [Answer([Say('Hi again.')])]);
    Check('a record that is not one is not taken',
      not T.Assistant.FromJson(TJSONObject(T.Own(GetJSON('{"messages":[{"role":"user","content":["x"]}]}')))));
    Check('a good one is', T.Assistant.FromJson(O));
    O.Free;
    CheckEqInt('  whole', I, T.Messages);
    T.Ask('Where were we?');
    S := T.Sent(0).Arrays['messages'].Objects[I].AsJSON;
    Check('  the AI knows that the changes are gone', (Pos('opened again', S) > 0) and
      (Pos('did not accept your changes in main.bas', S) > 0));

    Model := Default(TModelInfo);
    Model.Service := skDeepSeek;
    Model.Id := 'other';
    M := TJSONArray(T.Own(GetJSON('[{"role":"user","content":[{"type":"image"},{"type":"text","text":"x"}]},' +
      '{"role":"assistant","content":[{"type":"thinking","thinking":"","signature":"s"},{"type":"text","text":"y"}]}]')));
    Before := M.AsJSON;
    Body := TJSONObject(T.Own(BodyFor(Model, M)));
    CheckEq('another service: the conversation here is not touched', Before, M.AsJSON);
    CheckEq('  a picture is words', 'text', Body.Arrays['messages'].Objects[0].Arrays['content'].Objects[0].Strings['type']);
    Check('  a thought is there', Body.Arrays['messages'].Objects[1].Arrays['content'].Objects[0].Strings['thinking'] <> '');
    Check('  and nothing that only Anthropic takes', (Body.Find('fallbacks') = nil) and
      (Body.Find('output_config') = nil) and (Body.Arrays['tools'].Objects[0].Find('eager_input_streaming') = nil));
    ForgetThoughts(M);
    CheckEqInt('  what was thought is forgotten', 1, M.Objects[1].Arrays['content'].Count);
  finally
    T.Free;
    Disk.Free;
    DeleteDirectory(ExcludeTrailingPathDelimiter(Home), False);
  end;
end;

{ ---- OpenAI and Google ---- }

const
  { INVENTED, AND CUT IN TWO: whole, they look like keys to whoever scans a public
    repository, and on 2026-12-30 GitHub raised an alert about one. }
  OpenAiKey = 'sk-pro' + 'j-test-0123456789abcdefghijklmnopqrstuvwxyz';
  GoogleKey = 'AI' + 'zaTest0123456789abcdefghijklmnopqrstu';

{ An answer in events, each one a JSON. }
function Events(const AAll: array of String): TReply;
var
  S, All: String;
begin
  All := '';
  for S in AAll do
    All := All + 'event: x'#13#10'data: ' + S + #13#10#13#10;
  Result := Reply(200, All, 'Content-Type: text/event-stream'#13#10);
end;

function Done_(const AItem: String): String;
begin
  Result := '{"type":"response.output_item.done","output_index":0,"item":' + AItem + '}';
end;

const
  Completed = '{"type":"response.completed","response":{"status":"completed","usage":{"input_tokens":1000,' +
    '"input_tokens_details":{"cached_tokens":600,"cache_write_tokens":100},"output_tokens":50}}}';

procedure TestAiProtocol;
var
  G: TReply;
  R: TEventReader;
  Notes: TNotes;
  C: TAiClient;
  F: TFakeService;
  Ans: TAnswer;
  Body, Own, O: TJSONObject;
  A: TJSONArray;
  S, Words, Whole, Home: String;
  Same: Boolean;
  I: Integer;
  Other: TServiceKind;
  L: TModels;
  M: TModelInfo;
  Disk: TDisk;
  Files: TAiSources;
  T: TTalker;

  function Sent(AKind: TServiceKind; const AKey: String; const AReply: TReply): TAnswer;
  begin
    F := TFakeService.Create([AReply]);
    C := TAiClient.Create(AKey, AKind, F.Origin);
    try
      Result := C.Send(Body);
    finally
      S := F.Request(0);
      C.Free;
      F.Free;
    end;
  end;

  { How one that is no answer ends. }
  function Fails(AKind: TServiceKind; const AReply: TReply): String;
  var
    One: TAnswer;
  begin
    One := Sent(AKind, OpenAiKey, AReply);
    Words := One.Words;
    I := One.Wait;
    Result := FailureName(One.Failure);
    if One.Failure = faNone then
      Result := One.Reason;
    One.Content.Free;
  end;

  function Same_(AReader: TEventReaderClass): Boolean;
  var
    Cut: Integer;
  begin
    Result := True;
    for Cut := 1 to Length(G.Body) - 1 do
    begin
      R := AReader.Create;
      R.Feed(Copy(G.Body, 1, Cut));
      R.Feed(Copy(G.Body, Cut + 1, MaxInt));
      Result := Result and R.Done and (R.Content.AsJSON = Whole);
      R.Free;
    end;
  end;

begin
  Group('uaiprotocol: the keys and the models');

  Check('a key of OpenAI is one', LooksLikeKey(OpenAiKey, skOpenAI));
  Check('  and one of Anthropic is not', not LooksLikeKey(TestKey, skOpenAI) and
    KeyOfAnother(TestKey, skOpenAI, Other) and (Other = skAnthropic));
  Check('  nor one of DeepSeek', KeyOfAnother('sk-' + '0123456789abcdef0123456789abcdef', skOpenAI, Other) and
    (Other = skDeepSeek));
  Check('  and it is not of DeepSeek', KeyOfAnother(OpenAiKey, skDeepSeek, Other) and (Other = skOpenAI));
  { In two pieces, or GitHub takes it for a true one and refuses the push. }
  Check('  nor is an old one', KeyOfAnother('sk-0123456789abcdefghijT3Blb' + 'kFJ0123456789abcdefghij', skDeepSeek, Other) and
    (Other = skOpenAI));
  Check('both keys of Google are', LooksLikeKey(GoogleKey, skGoogle) and
    LooksLikeKey('AQ' + '.Test0123456789_abcdefghijklmnopqrstu', skGoogle));
  Check('  and are told from the others', KeyOfAnother(GoogleKey, skOpenAI, Other) and (Other = skGoogle) and
    KeyOfAnother(OpenAiKey, skGoogle, Other) and (Other = skOpenAI));
  Check('  but a long word is of nobody', not KeyOfAnother(StringOfChar('x', 40), skAnthropic, Other));

  for Other in [skOpenAI, skGoogle] do
  begin
    L := ListedModels(Other);
    Same := Length(L) > 0;
    for M in L do
      Same := Same and (M.Service = Other) and M.Sees and (M.MostOut > 0) and
        ModelFrom(WordsOf(M), L[0]) and (L[0].Id = M.Id) and
        (Abs(ListedCost(Other, M.Id, 1000, 0, 0, 1000) - (M.Input + M.Output) / 1000) < 1e-9);
    Check('the models of ' + SERVICES[Other].Name + ' have a price and are kept', Same);
  end;
  Check('a long request to OpenAI costs more', Abs(ListedCost(skOpenAI, 'gpt-6.2-sol', 300000, 0, 0, 100000) - 2.7) < 1e-9);
  Check('  and what goes into the cache too', Abs(ListedCost(skOpenAI, 'gpt-6.2-sol', 0, 0, 100000, 0) - 0.25) < 1e-9);
  Check('no price is made up', ListedCost(skGoogle, 'gpt-6.2-sol', 1, 1, 1, 1) < 0);
  Check('a name that would change the address is not taken',
    not ModelFrom('{"service":"Google","id":"../x?key=1"}', M));

  Group('uaiprotocol: what comes from OpenAI');

  G := Events(['{"type":"response.created","response":{"id":"r"}}',
    '{"type":"response.output_item.added","output_index":0,"item":{"type":"reasoning","id":"rs_1","encrypted_content":"half"}}',
    Done_('{"type":"reasoning","id":"rs_1","summary":[],"encrypted_content":"whole","status":"completed"}'),
    '{"type":"response.output_text.delta","delta":"I "}',
    Done_('{"type":"message","id":"msg_1","role":"assistant","phase":"commentary","content":[{"type":"output_text","text":"I w\u00edll."}]}'),
    Done_('{"type":"function_call","id":"fc_1","call_id":"call_1","name":"read_file","arguments":"{\"path\":\"a.bas\"}"}'),
    Done_('{"type":"function_call","id":"fc_2","call_id":"call_2","name":"check_program","arguments":""}'),
    Done_('{"type":"function_call","id":"fc_3","call_id":"call_3","name":"write_file","arguments":"{\"path\":"}'),
    Completed]);
  R := TOpenAiReader.Create;
  Notes := TNotes.Create;
  R.OnNote := @Notes.Take;
  R.Feed(G.Body);
  Whole := R.Content.AsJSON;
  Check('it ended', R.Done and (R.Reason = 'end_turn'));
  CheckEq('the words are told once', 'I w'#$C3#$AD'll.|', Notes.All);
  CheckEqInt('a thought, a phase, a text and three calls', 6, R.Content.Count);
  CheckEq('  the thought is the one that is whole', 'whole',
    R.Content.Objects[0].Objects['item'].Strings['encrypted_content']);
  CheckEq('  a call has the name of the call, and not of the item', 'call_1', R.Content.Objects[3].Strings['id']);
  CheckEq('  and an object', 'a.bas', R.Content.Objects[3].Objects['input'].Strings['path']);
  CheckEqInt('  that may be empty', 0, R.Content.Objects[4].Objects['input'].Count);
  Check('  or says that it is broken', R.Content.Objects[5].Objects['input'].Find('INVALID_JSON') <> nil);
  Check('what was in the cache is counted once', (R.Usage.Fresh = 300) and (R.Usage.Cached = 600) and
    (R.Usage.Written = 100) and (R.Usage.Output = 50));
  R.Free;
  Notes.Free;
  Check('cut at any byte it is the same', Same_(TOpenAiReader));

  Body := TJSONObject(GetJSON('{"model":"gpt-6.2-sol","max_tokens":64000,"stream":true,' +
    '"system":[{"type":"text","text":"Be good."}],' +
    '"tools":[{"name":"run","description":"runs","input_schema":{"type":"object","properties":{"input":{"type":"string"}},"required":[]}}],' +
    '"messages":[{"role":"user","content":[{"type":"image","source":{"type":"base64","media_type":"image/png","data":"UE5H"}},' +
    '{"type":"document","source":{"type":"base64","media_type":"application/pdf","data":"UERG"}},{"type":"text","text":"Look"}]},' +
    '{"role":"assistant","content":' + Whole + '},' +
    '{"role":"user","content":[{"type":"tool_result","tool_use_id":"call_1","content":"x = 1"},' +
    '{"type":"tool_result","tool_use_id":"call_2","content":"no host","is_error":true},' +
    '{"type":"tool_result","tool_use_id":"call_3","content":"bad","is_error":true},' +
    '{"type":"text","text":"1.png of look_at_program:"},' +
    '{"type":"image","source":{"type":"base64","media_type":"image/png","data":"UE5H"}}]},' +
    '{"role":"assistant","content":[{"type":"thinking","thinking":"of another","signature":"s"},{"type":"text","text":"Cut"},' +
    '{"type":"openai_thought","item":{"type":"reasoning","id":"rs_9","summary":[],"encrypted_content":"alone"}}]},' +
    '{"role":"user","content":[{"type":"text","text":"Go on."}]}]}'));
  Disk := nil;
  T := nil;
  Home := IncludeTrailingPathDelimiter(GetTempDir) + Format('phosphor-ai-two-%d', [GetProcessID]) + PathDelim;
  try
    Group('uaiprotocol: what goes to OpenAI');

    Own := OpenAiBody(Body);
    try
      Check('nothing is kept there', not Own.Booleans['store'] and Own.Booleans['stream']);
      CheckEqInt('how much it may write', 64000, Own.Integers['max_output_tokens']);
      Check('a tool, whose arguments may be left out', not Own.Arrays['tools'].Objects[0].Booleans['strict'] and
        (Own.Arrays['tools'].Objects[0].Strings['type'] = 'function'));
      A := Own.Arrays['input'];
      Check('the instructions come first, where the cache takes them', (Own.Find('instructions') = nil) and
        (A.Objects[0].Strings['role'] = 'developer') and (A.Objects[0].Strings['content'] = 'Be good.'));
      A.Delete(0);
      Whole := '';
      for I := 0 to A.Count - 1 do
        Whole := Whole + A.Objects[I].Strings['type'] + ' ';
      CheckEq('each thing is an item, in its order', 'message reasoning message function_call function_call function_call ' +
        'function_call_output function_call_output function_call_output message message message ', Whole);
      CheckEq('  a picture', 'data:image/png;base64,UE5H',
        A.Objects[0].Arrays['content'].Objects[0].Strings['image_url']);
      CheckEq('  a PDF', 'data:application/pdf;base64,UERG',
        A.Objects[0].Arrays['content'].Objects[1].Strings['file_data']);
      Check('  the thought goes back as it came, without its state', (A.Objects[1].Strings['encrypted_content'] = 'whole') and
        (A.Objects[1].Strings['id'] = 'rs_1') and (A.Objects[1].Find('status') = nil));
      CheckEq('  and the phase of the words', 'commentary', A.Objects[2].Strings['phase']);
      CheckEq('  a call', '{"path":"a.bas"}', StringReplace(A.Objects[3].Strings['arguments'], ' ', '', [rfReplaceAll]));
      Check('  its answer, and one that failed', (A.Objects[6].Strings['output'] = 'x = 1') and
        (A.Objects[7].Strings['output'] = 'It failed: no host'));
      Check('  a thought with nothing after it, or of another service, does not go',
        (Pos('alone', Own.AsJSON) = 0) and (Pos('of another', Own.AsJSON) = 0));
    finally
      Own.Free;
    end;

    Ans := Sent(skOpenAI, OpenAiKey, G);
    CheckEq('a request to it', 'faNone', FailureName(Ans.Failure));
    Ans.Content.Free;
    Check('  has its address and its key', (Pos('POST /v1/responses HTTP', S) = 1) and
      (Pos('authorization: bearer ' + OpenAiKey, LowerCase(S)) > 0));
    Check('  and nothing of Anthropic', Pos('anthropic', LowerCase(Copy(S, 1, Pos(#13#10#13#10, S)))) = 0);
    Check('  the body here is not touched', Body.Find('messages') <> nil);

    CheckEq('an answer that was cut', 'max_tokens', Fails(skOpenAI,
      Events(['{"type":"response.incomplete","response":{"incomplete_details":{"reason":"max_output_tokens"}}}'])));
    CheckEq('one that was refused', 'refusal', Fails(skOpenAI,
      Events([Done_('{"type":"message","content":[{"type":"refusal","refusal":"no"}]}'), Completed])));
    CheckEq('  or stopped by a filter', 'refusal', Fails(skOpenAI,
      Events(['{"type":"response.incomplete","response":{"incomplete_details":{"reason":"content_filter"}}}'])));
    CheckEq('one that failed', 'faBusy', Fails(skOpenAI,
      Events(['{"type":"response.failed","response":{"error":{"code":"server_error","message":"oops"}}}'])));
    CheckEq('  in an event of its own', 'faTooMany', Fails(skOpenAI,
      Events(['{"type":"error","code":"rate_limit_exceeded","message":"slow"}'])));
    CheckEq('one that did not end', 'faNetwork', Fails(skOpenAI, Events([Done_('{"type":"message","content":[]}')])));
    CheckEq('no credit is not a wait', 'faCredit', Fails(skOpenAI, Reply(429,
      '{"error":{"type":"insufficient_quota","code":"credit_balance_exhausted","message":"You exceeded"}}')));
    Check('  and says where to add it', Pos('platform.openai.com', Words) > 0);
    CheckEq('nor is a limit of the account', 'faSpending', Fails(skOpenAI, Reply(429,
      '{"error":{"type":"insufficient_quota","code":"project_spend_limit_exceeded","message":"x"}}')));
    Check('  which is of OpenAI', (Pos('OpenAI', Words) > 0) and (Pos('Anthropic', Words) = 0));
    CheckEq('too many', 'faTooMany', Fails(skOpenAI, Reply(429,
      '{"error":{"type":"requests","code":"rate_limit_exceeded","message":"x"}}', 'Retry-After: 9'#13#10)));
    CheckEqInt('  and how long to wait', 9, I);
    CheckEq('a wrong key', 'faKey', Fails(skOpenAI, Reply(401, '{"error":{"code":"invalid_api_key"}}')));
    CheckEq('a model that is not there', 'faModel', Fails(skOpenAI, Reply(404, '{"error":{"code":"model_not_found"}}')));
    CheckEq('a request that its rules stop', 'faRefused', Fails(skOpenAI, Reply(400,
      '{"error":{"type":"invalid_request_error","code":"invalid_prompt","message":"flagged"}}')));
    CheckEq('  but not of a picture, which may be taken out', 'faOther', Fails(skOpenAI, Reply(400,
      '{"error":{"code":"image_content_policy_violation","message":"x"}}')));
    CheckEq('  or in the middle', 'faRefused', Fails(skOpenAI,
      Events(['{"type":"response.failed","response":{"error":{"code":"bio_policy","message":"x"}}}'])));
    CheckEq('too long', 'faTooLarge', Fails(skOpenAI, Reply(400,
      '{"error":{"type":"invalid_request_error","code":"context_length_exceeded","message":"x"}}')));

    Group('uaiprotocol: what comes from Google');

    G := Events(['{"candidates":[{"content":{"role":"model","parts":[{"text":"hidden","thought":true}]}}],"usageMetadata":{"promptTokenCount":1000}}',
      '{"candidates":[{"content":{"role":"model","parts":[{"text":"I "}]}}]}',
      '{"candidates":[{"content":{"role":"model","parts":[{"text":"will.","thoughtSignature":"QUJD"}]}}]}',
      '{"candidates":[{"content":{"role":"model","parts":[{"functionCall":{"id":"f1","name":"read_file","args":{"path":"a.bas"}},"thoughtSignature":"REVG"},' +
      '{"functionCall":{"name":"check_program"}}]}}]}',
      '{"candidates":[{"content":{"role":"model","parts":[{"text":"","thoughtSignature":"R0hJ"}]},"finishReason":"STOP"}],' +
      '"usageMetadata":{"promptTokenCount":1000,"cachedContentTokenCount":600,"candidatesTokenCount":40,"thoughtsTokenCount":10}}']);
    R := TGoogleReader.Create;
    Notes := TNotes.Create;
    R.OnNote := @Notes.Take;
    R.Feed(G.Body);
    Check('it ended', R.Done and (R.Reason = 'end_turn'));
    CheckEq('the words are told whole, and what it thought is not', 'I will.|', Notes.All);
    CheckEqInt('two texts, for one is signed, two calls, and three signatures', 7, R.Content.Count);
    CheckEq('  a call keeps its name', 'f1', R.Content.Objects[4].Strings['id']);
    Check('  and one that has none gets it', Length(R.Content.Objects[5].Strings['id']) > 20);
    Check('the last totals count, and what it thought is paid', (R.Usage.Fresh = 400) and (R.Usage.Cached = 600) and
      (R.Usage.Output = 50));
    R.Content.Objects[5].Strings['id'] := 'f2';
    Whole := R.Content.AsJSON;
    R.Free;
    Notes.Free;

    G := Events(['{"candidates":[{"content":{"parts":[{"text":"Ol\u00e1"}]}}]}',
      '{"candidates":[{"content":{"parts":[{"functionCall":{"id":"f1","name":"a","args":{}}}]},"finishReason":"STOP"}]}']);
    R := TGoogleReader.Create;
    R.Feed(G.Body);
    S := Whole;
    Whole := R.Content.AsJSON;
    R.Free;
    Check('cut at any byte it is the same', Same_(TGoogleReader));
    Whole := S;

    R := TGoogleReader.Create;
    R.Feed(Events(['{"candidates":[{"content":{"parts":[{"text":"Hello","thoughtSignature":"QUJD"},{"text":" "},' +
      '{"text":"you","thoughtSignature":"REVG"}]},"finishReason":"STOP"}]}']).Body);
    O := TJSONObject.Create(['model', 'x', 'messages', TJSONArray.Create([
      TJSONObject.Create(['role', 'assistant', 'content', R.Take])])]);
    R.Free;
    Own := GoogleBody(O);
    S := '';
    for I := 0 to 2 do
      S := S + Own.Arrays['contents'].Objects[0].Arrays['parts'].Objects[I].Strings['text'];
    CheckEq('a space between two signed texts goes back', 'Hello you', S);
    Own.Free;
    O.Free;

    Group('uaiprotocol: what goes to Google');

    Body.Arrays['messages'].Objects[1].Arrays['content'] := TJSONArray(GetJSON(Whole));
    Body.Arrays['messages'].Objects[2].Arrays['content'] := TJSONArray(GetJSON(
      '[{"type":"tool_result","tool_use_id":"f1","content":"x = 1"},{"type":"tool_result","tool_use_id":"f2","content":"no","is_error":true},' +
      '{"type":"text","text":"1.png of look_at_program:"},{"type":"image","source":{"media_type":"image/png","data":"UE5H"}},' +
      '{"type":"text","text":"(one was not taken)"},{"type":"text","text":"2.png of look_at_program:"},{"type":"image","source":{"media_type":"image/png","data":"UE5I"}},' +
      '{"type":"text","text":"the end"}]'));
    Body.Arrays['messages'].Objects[3].Arrays['content'] := TJSONArray(GetJSON(
      '[{"type":"thinking","thinking":"of another"},{"type":"tool_use","id":"t1","name":"run","input":{}},{"type":"tool_use","id":"t2","name":"run","input":{}}]'));
    Own := GoogleBody(Body);
    try
      CheckEq('the instructions', 'Be good.',
        Own.Objects['systemInstruction'].Arrays['parts'].Objects[0].Strings['text']);
      Check('nothing that it does not know', (Own.Find('model') = nil) and (Own.Find('stream') = nil));
      CheckEq('how much it thinks', 'medium',
        Own.Objects['generationConfig'].Objects['thinkingConfig'].Strings['thinkingLevel']);
      CheckEq('a tool', 'run', Own.Arrays['tools'].Objects[0].Arrays['functionDeclarations'].Objects[0].Strings['name']);
      A := Own.Arrays['contents'];
      Check('who speaks', (A.Objects[0].Strings['role'] = 'user') and (A.Objects[1].Strings['role'] = 'model'));
      CheckEq('  a PDF', 'application/pdf',
        A.Objects[0].Arrays['parts'].Objects[1].Objects['inlineData'].Strings['mimeType']);
      CheckEqInt('  five parts, and no block of ours', 5, A.Objects[1].Arrays['parts'].Count);
      Whole := '';
      for I := 0 to 4 do
        Whole := Whole + A.Objects[1].Arrays['parts'].Objects[I].Get('thoughtSignature', '-') + ' ';
      CheckEq('  the signatures are where they were', '- QUJD REVG - R0hJ ', Whole);
      CheckEq('    the last one with no words', '', A.Objects[1].Arrays['parts'].Objects[4].Strings['text']);
      CheckEqInt('  the answers, with the pictures inside', 2, A.Objects[2].Arrays['parts'].Count);
      O := A.Objects[2].Arrays['parts'].Objects[0].Objects['functionResponse'];
      CheckEq('  each with the name of its call', 'read_file', O.Strings['name']);
      CheckEqInt('  the pictures', 2, O.Arrays['parts'].Count);
      Check('  each named in the answer', (O.Arrays['parts'].Objects[1].Objects['inlineData'].Strings['displayName'] = 'picture2') and
        (O.Objects['response'].Arrays['pictures'].Objects[1].Objects['picture'].Strings['$ref'] = 'picture2') and
        (O.Objects['response'].Arrays['pictures'].Objects[1].Strings['what'] = '(one was not taken)'#10'2.png of look_at_program:') and
        (O.Objects['response'].Strings['after_them'] = 'the end'));
      Check('  a call of another service has the mark that Google takes, once',
        (A.Objects[3].Arrays['parts'].Objects[0].Strings['thoughtSignature'] = 'skip_thought_signature_validator') and
        (A.Objects[3].Arrays['parts'].Objects[1].Find('thoughtSignature') = nil));
    finally
      Own.Free;
    end;

    Body.Strings['model'] := 'gemini-4-hydrogen';
    Ans := Sent(skGoogle, GoogleKey, G);
    CheckEq('a request to it', 'faNone', FailureName(Ans.Failure));
    Ans.Content.Free;
    Check('  has the model in its address', Pos('POST /v1beta/models/gemini-4-hydrogen:streamGenerateContent?alt=sse HTTP', S) = 1);
    Check('  and the key in a header, and only there', (Pos('x-goog-api-key: ' + LowerCase(GoogleKey), LowerCase(S)) > 0) and
      (Pos(GoogleKey, Copy(S, Pos(GoogleKey, S) + 5, MaxInt)) = 0));

    CheckEq('an answer that was cut', 'max_tokens', Fails(skGoogle,
      Events(['{"candidates":[{"content":{"parts":[{"text":"x"}]},"finishReason":"MAX_TOKENS"}]}'])));
    CheckEq('one that was refused', 'refusal', Fails(skGoogle, Events(['{"candidates":[{"finishReason":"SAFETY"}]}'])));
    CheckEq('  or not even read', 'refusal', Fails(skGoogle, Events(['{"promptFeedback":{"blockReason":"PROHIBITED_CONTENT"}}'])));
    CheckEq('  or stopped by a rule', 'refusal', Fails(skGoogle, Events(['{"candidates":[{"finishReason":"ESCALATION"}]}'])));
    CheckEq('an account that is limited is not asked again', 'faDenied', Fails(skGoogle,
      Events(['{"candidates":[{"finishReason":"PUP_LIMITED_DISABLED"}]}'])));
    CheckEq('a signature that is missing', 'faThoughts', Fails(skGoogle, Reply(400,
      '{"error":{"code":400,"message":"Function call is missing a thought_signature in functionCall parts.","status":"INVALID_ARGUMENT"}}')));
    CheckEq('an answer with only a signature is asked again', 'faBusy', Fails(skGoogle,
      Events(['{"candidates":[{"content":{"parts":[{"text":"","thoughtSignature":"QUJD"}]},"finishReason":"STOP"}]}'])));
    CheckEq('numbers that are none are not a fault', 'end_turn', Fails(skGoogle,
      Events(['{"candidates":[{"content":{"parts":[{"text":"x"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":1e300}}'])));
    CheckEqInt('  nor is a wait', 0, GoogleWait('{"error":{"details":[{"retryDelay":"NaNs"}]}}'));
    CheckEq('a call written badly is asked again', 'faBusy', Fails(skGoogle,
      Events(['{"candidates":[{"finishReason":"MALFORMED_FUNCTION_CALL","finishMessage":"bad"}]}'])));
    CheckEq('  and so is an empty answer', 'faBusy', Fails(skGoogle, Events(['{"candidates":[{"finishReason":"STOP"}]}'])));
    CheckEq('an error in the middle', 'faBusy', Fails(skGoogle,
      Events(['{"candidates":[{"content":{"parts":[{"text":"x"}]}}]}', '{"error":{"code":503,"message":"x","status":"UNAVAILABLE"}}'])));
    CheckEq('one that did not end', 'faNetwork', Fails(skGoogle,
      Events(['{"candidates":[{"content":{"parts":[{"text":"x"}]}}]}'])));
    { As the true service answered on 2026-12-30. }
    CheckEq('a wrong key, which comes as a wrong request', 'faKey', Fails(skGoogle, Reply(400,
      '{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT",' +
      '"details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"API_KEY_INVALID"}]}}')));
    CheckEq('a tier that ended', 'faTooMany', Fails(skGoogle, Reply(429,
      '{"error":{"code":429,"message":"You exceeded your current quota","status":"RESOURCE_EXHAUSTED",' +
      '"details":[{"@type":"x","retryDelay":"34.2s"}]}}')));
    CheckEqInt('  how long to wait is in its words', 35, I);
    Check('  and the person reads them', Pos('current quota', Words) > 0);
    CheckEq('a model that is not for a key without billing', 'faCredit', Fails(skGoogle, Reply(429,
      '{"error":{"code":429,"message":"Quota exceeded for metric: x/generate_content_free_tier_input_token_count, limit: 0, model: gemini-4-carbon","status":"RESOURCE_EXHAUSTED"}}')));
    Check('  and the person is told so', Pos('billing', Words) > 0);
    { As the true service answered on 2026-12-30, after twenty requests. }
    CheckEq('the free use of a day', 'faCredit', Fails(skGoogle, Reply(429,
      '{"error":{"code":429,"message":"You exceeded your current quota. Please retry in 12h53m16.2s.","status":"RESOURCE_EXHAUSTED",' +
      '"details":[{"@type":"x","violations":[{"quotaId":"GenerateRequestsPerDayPerProjectPerModel-FreeTier","quotaValue":"20"}]},' +
      '{"@type":"y","retryDelay":"46396s"}]}}')));
    Check('  is not one to try again in a minute', (Pos('today', Words) > 0) and (Pos('minute', Words) = 0));
    CheckEq('  and one of a minute still is', 'faTooMany', Fails(skGoogle, Reply(429,
      '{"error":{"code":429,"message":"x","status":"RESOURCE_EXHAUSTED",' +
      '"details":[{"@type":"x","violations":[{"quotaId":"GenerateRequestsPerMinutePerProjectPerModel-FreeTier"}]}]}}')));
    CheckEq('no credit', 'faCredit', Fails(skGoogle, Reply(402, '{"error":{"code":"payment_required","message":"x"}}')));
    CheckEq('too long', 'faTooLarge', Fails(skGoogle, Reply(400,
      '{"error":{"code":400,"message":"The input token count (2000000) exceeds the maximum number of tokens allowed (1048576).","status":"INVALID_ARGUMENT"}}')));

    Group('uaiprotocol: a whole request, and another service in the middle');

    ForceDirectories(Home);
    Disk := TDisk.Create;
    WriteWholeFile(Home + 'main.bas', 'println 1'#10);
    SetLength(Files, 1);
    Files[0] := Source(Home + 'main.bas', 'println 1'#10);
    T := TTalker.Create(TAiDraft.Create(@Disk.Text), Files, [
      Events([Done_('{"type":"reasoning","id":"rs_1","summary":[],"encrypted_content":"secret"}'),
        Done_('{"type":"function_call","call_id":"call_1","name":"edit_file","arguments":"{\"path\":\"main.bas\",\"old_text\":\"1\",\"new_text\":\"2\"}"}'),
        Completed]),
      Events([Done_('{"type":"message","content":[{"type":"output_text","text":"Done."}]}'), Completed])]);
    T.With_.Model := ListedModels(skOpenAI)[0];
    T.With_.Key := OpenAiKey;
    S := T.Ask('Print 2');
    Check('OpenAI changes the draft', Pos('step[Changing main.bas]', S) > 0);
    Check('  and says so', Pos('words[Done.]', S) > 0);
    CheckEq('  as it was asked', 'println 2'#10, T.Assistant.Draft.Changes[0].New);
    Check('  the thought went back', Pos('"secret"', T.Service.Request(1)) > 0);
    Check('  what it cost is known', Abs(T.Assistant.Cost - 2 * ListedCost(skOpenAI, 'gpt-6.2-sol', 300, 600, 100, 50)) < 1e-9);

    { The same model with a key of another account. }
    T.Again([Reply(400, '{"error":{"code":"invalid_encrypted_content","message":"x"}}'),
      Events([Done_('{"type":"message","content":[{"type":"output_text","text":"Still here."}]}'), Completed])]);
    Check('what another account thought is forgotten, and it goes on', Pos('words[Still here.]', T.Ask('Hello?')) > 0);
    Check('  the second time without it', (Pos('"secret"', T.Service.Request(0)) > 0) and
      (Pos('"secret"', T.Service.Request(1)) = 0));
    T.Again([Reply(400, '{"error":{"code":"invalid_prompt","message":"flagged"}}')]);
    I := T.Messages;
    T.Ask('Something bad');
    CheckEqInt('a request that was stopped does not stay', I, T.Messages);

    T.Again([Events(['{"candidates":[{"content":{"parts":[{"functionCall":{"id":"g1","name":"edit_file","args":' +
        '{"path":"main.bas","old_text":"2","new_text":"3"}},"thoughtSignature":"U0lH"}]},"finishReason":"STOP"}]}']),
      Events(['{"candidates":[{"content":{"parts":[{"text":"It is 3."}]},"finishReason":"STOP"}]}'])]);
    T.With_.Model := ListedModels(skGoogle)[0];
    T.With_.Key := GoogleKey;
    S := T.Ask('Now 3');
    Check('Google goes on from there', Pos('words[It is 3.]', S) > 0);
    CheckEq('  in the same draft', 'println 3'#10, T.Assistant.Draft.Changes[0].New);
    Check('  and does not see what OpenAI thought', Pos('secret', T.Service.Request(0)) = 0);
    Check('  its signature went back', Pos('"U0lH"', T.Service.Request(1)) > 0);

    T.Again([Answer([Say('Yes.')])]);
    T.With_.Model := ClaudeModel(0);
    T.With_.Key := TestKey;
    Check('and Anthropic after both', Pos('words[Yes.]', T.Ask('Is it good?')) > 0);
    S := T.Sent(0).Arrays['messages'].AsJSON;
    Check('  with no block that it does not know', (Pos('google_', S) = 0) and (Pos('openai_', S) = 0));
    Check('  and every call of the past', (Pos('"call_1"', S) > 0) and (Pos('"g1"', S) > 0));
  finally
    Body.Free;
    T.Free;
    Disk.Free;
    if DirectoryExists(Home) then
      DeleteDirectory(ExcludeTrailingPathDelimiter(Home), False);
  end;
end;

procedure TestAiTalk;
var
  T, T2: TTalk;
  Folder: String;
  O, O2: TJSONObject;
  I: Integer;
begin
  Group('uaitalk: what the person reads');

  Folder := IncludeTrailingPathDelimiter(GetTempDir) + Format('phosphor-ai-record-%d', [GetProcessID]);
  T := TTalk.Create;
  T2 := TTalk.Create;
  O := TJSONObject.Create;
  try
    T.Add(spPerson, 'Do it'#13#10'now', 'a.png');
    T.Add(spEditor, 'Reading');
    T.Change('Writing');
    T.Add(spAssistant, 'Ol'#$C3#$A1);
    CheckEq('as a text', AdjustLineBreaks('You:'#10'Do it'#10'now'#10'[a.png]'#10#10'Writing'#10#10'Assistant:'#10'Ol'#$C3#$A1), T.Plain);
    O.Add('talk', T.AsJson);
    Check('it is kept', KeepTalk(Folder, 'x' + PathDelim + 'a.bas', O));
    Check('  and again over it', KeepTalk(Folder, 'x' + PathDelim + 'a.bas', O));
    O2 := KeptTalk(Folder, 'x' + PathDelim + 'a.bas');
    Check('  and read', O2 <> nil);
    if O2 <> nil then
      T2.FromJson(O2.Arrays['talk']);
    CheckEq('  the same', T.Plain, T2.Plain);
    O2.Free;
    Check('another program has none', KeptTalk(Folder, 'x' + PathDelim + 'b.bas') = nil);
    ForgetTalk(Folder, 'x' + PathDelim + 'a.bas');
    Check('forgotten, there is none', KeptTalk(Folder, 'x' + PathDelim + 'a.bas') = nil);
    T.Drop(1);
    CheckEqInt('what comes back to the box is taken out', 1, T.Count);
    for I := 1 to 30 do
      T.Add(spEditor, StringOfChar('x', 10000));
    Check('it does not grow for ever', T.Count <= 20);
  finally
    O.Free;
    T.Free;
    T2.Free;
    DeleteDirectory(Folder, False);
  end;
end;

{ ----------------------------------------- the differences, what goes with a request - }

procedure TestAiDiff;

  { The new text, made of the old one and the parts. }
  function Applied(const AOld, ANew: String): String;
  var
    A, B, C: TStringArray;
    P: TDiffPart;
    I, At: Integer;
  begin
    A := LinesOf(AOld);
    B := LinesOf(ANew);
    C := nil;
    At := 0;
    for P in DiffOf(A, B) do
    begin
      for I := At to P.OldFirst - 1 do
        Insert(A[I], C, Length(C));
      for I := P.NewFirst to P.NewFirst + P.NewCount - 1 do
        Insert(B[I], C, Length(C));
      At := P.OldFirst + P.OldCount;
    end;
    for I := At to High(A) do
      Insert(A[I], C, Length(C));
    Result := String.Join(#10, C);
  end;

  function Shown(const AOld, ANew: String; AAround: Integer): String;
  const
    Marks: array[TDiffKind] of Char = (' ', '-', '+', '~');
  var
    L: TDiffLine;
  begin
    Result := '';
    for L in DiffLines(AOld, ANew, AAround) do
      Result := Result + Marks[L.Kind] + L.Text + '|';
  end;

var
  I, K, Plus, Minus: Integer;
  A, B: String;
  Good: Boolean;
begin
  Group('uaidiff: what changed');
  CheckEqInt('an empty text has a line', 1, Length(LinesOf('')));
  CheckEqInt('a last break begins no other', 2, Length(LinesOf('a'#10'b'#10)));
  CheckEqInt('  but an empty line is one', 3, Length(LinesOf('a'#10'b'#10#10)));
  CheckEqInt('the same text has no part', 0, Length(DiffOf(LinesOf('a'#10'b'), LinesOf('a'#10'b'))));
  CheckEq('one line for another', '~| b|-c|+x| d|~|', Shown('a'#10'b'#10'c'#10'd'#10'e', 'a'#10'b'#10'x'#10'd'#10'e', 1));
  CheckEq('a line in the middle', '~|+x|~|', Shown('a'#10'b', 'a'#10'x'#10'b', 0));
  CheckEq('two changes that are near share what is between', '-a|+x| b|-c|+y|', Shown('a'#10'b'#10'c', 'x'#10'b'#10'y', 3));
  CheckEq('a new file', '+a|+b|', Shown('', 'a'#10'b'#10, 3));
  CheckEq('one that was emptied', '-a|', Shown('a'#10, '', 3));
  CountChanges('a'#10'b'#10'c', 'a'#10'x'#10'y'#10'c', Plus, Minus);
  Check('counted', (Plus = 2) and (Minus = 1));

  { Few letters, so that lines repeat. }
  RandSeed := 7;
  Good := True;
  for I := 1 to 3000 do
  begin
    A := '';
    B := '';
    for K := 1 to Random(12) do
      A := A + Chr(97 + Random(3)) + #10;
    for K := 1 to Random(12) do
      B := B + Chr(97 + Random(3)) + #10;
    if Applied(A, B) <> String.Join(#10, LinesOf(B)) then
      Good := False;
  end;
  Check('over the old text it always makes the new one', Good);
  A := '';
  B := '';
  for I := 1 to 6000 do
  begin
    A := A + 'a' + IntToStr(I) + #10;
    B := B + 'b' + IntToStr(I) + #10;
  end;
  Check('  and of large texts too', Applied(A, B) = String.Join(#10, LinesOf(B)));
end;

procedure TestAiAttach;
const
  Png = #$89'PNG'#13#10#$1A#10'rest';
var
  A: TAttachments;
  B: TJSONArray;
  M: TModelInfo;
  S: String;

  function Defect(const AName, ABytes: String): Boolean;
  begin
    Result := False;
    try
      AttachmentOf(AName, ABytes);
    except
      on E: EAiAttach do
        Result := Pos(AName, E.Message) > 0;
    end;
  end;

begin
  Group('uaiattach: what goes with a request');
  A := nil;
  Insert(AttachmentOf('a.txt', Png), A, 0);
  S := #$89'PNG'#13#10#$1A#10#0#0#0#13'IHDR'#0#0#11#184#0#0#0#9;
  Check('a picture of 3000 pixels fits', PngFits(S, 3000));
  S[20] := #185;
  Check('  and one more does not', not PngFits(S, 3000));
  Check('  in the other side too', not PngFits(Copy(S, 1, 16) + Copy(S, 21, 4) + Copy(S, 17, 4), 3000));
  Check('a picture is one by its bytes', (A[0].Kind = akPicture) and (A[0].Media = 'image/png'));
  Insert(AttachmentOf('b.pdf', '%PDF-1.7 x'), A, 1);
  Check('so is a PDF', A[1].Kind = akDocument);
  Insert(AttachmentOf('c "1".csv', 'pre'#$E7'o'#13#10), A, 2);
  CheckEq('a text of an older Windows', 'pre'#$C3#$A7'o'#13#10, A[2].Data);
  CheckEq('one in UTF-16', 'a'#$C3#$A7, AttachmentOf('d', #$FF#$FE'a'#0#$E7#0).Data);
  CheckEq('one with a mark at the start', 'a', AttachmentOf('d', #$EF#$BB#$BF'a').Data);
  Check('what is nothing of these is refused', Defect('x.exe', 'MZ'#0#1));
  Check('  and what is empty', Defect('e.txt', ''));
  Check('  and a picture that is too large', Defect('p.png', Png + StringOfChar('x', MostPicture)));
  Check('  and such a text', Defect('t.txt', StringOfChar('x', MostText + 1)));
  B := BlocksOf(A);
  CheckEq('a picture goes in base64', 'iVBORw0KGgpyZXN0', B.Objects[0].Objects['source'].Strings['data']);
  CheckEq('a PDF is a document', 'document', B.Objects[1].Strings['type']);
  CheckEq('a text has its name', '<attached name="c _1_.csv">'#10'pre'#$C3#$A7'o'#10#10'</attached>',
    B.Objects[2].Strings['text']);
  B.Free;
  Check('nothing is nil', BlocksOf(nil) = nil);
  CheckEq('the names', 'a.txt, b.pdf, c "1".csv', NamesOf(A));
  M := ClaudeModel(0);
  CheckEq('Claude takes all of it', '', AttachDefect(A, M));
  M.Sees := False;
  Check('one that does not see says so', Pos(M.Name, AttachDefect(A, M)) > 0);
end;
