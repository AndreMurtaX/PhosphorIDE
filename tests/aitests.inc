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
