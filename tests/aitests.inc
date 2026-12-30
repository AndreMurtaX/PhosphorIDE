{ ---------------------------------------------------------- the assistant - }

const
  TestKey = 'sk-ant-test-0123456789abcdefghijklmnopqrstuv';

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
end;

{ Every way to change a few lines, by both: what the merge gives has each change, or it
  gives nothing. }
procedure TestAiMergeAll;
var
  Base, Mine, Theirs, Both: String;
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

    D.Accepted('game/new.bas');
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
