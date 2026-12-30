{ A CONVERSATION FOR THE TESTS: it asks, tells what happened in one line, and answers what
  the person would. Included by both test programs, which have aiservice. }

type
  TTalker = class
  private
    FFiles: TAiSources;
    FOwned: TFPList;
  public
    Assistant: TAiAssistant;
    Service: TFakeService;
    With_: TAiSettings;
    Yes, StopAtAsk: Boolean;
    StopAfter: Integer;        // ms; 0: it is not stopped
    Bad: String;               // the words of the last error
    constructor Create(ADraft: TAiDraft; const AFiles: TAiSources;
      const AReplies: array of TReply);
    destructor Destroy; override;
    { Another service, with other replies. }
    procedure Again(const AReplies: array of TReply);
    function Ask(const ARequest: String; AAttached: TJSONArray = nil): String;
    { The body of a request that the service had. }
    function Sent(AIndex: Integer): TJSONObject;
    function Messages: Integer;
    { Freed with this one. }
    function Own(AData: TObject): TObject;
  end;

constructor TTalker.Create(ADraft: TAiDraft; const AFiles: TAiSources;
  const AReplies: array of TReply);
begin
  FFiles := AFiles;
  FOwned := TFPList.Create;
  Assistant := TAiAssistant.Create(ADraft);
  With_ := Default(TAiSettings);
  With_.Model := ClaudeModel(0);
  With_.Key := TalkKey;
  With_.Limit := 3;
  With_.Seconds := 5;
  Again(AReplies);
end;

destructor TTalker.Destroy;
var
  I: Integer;
begin
  Assistant.Free;
  Service.Free;
  for I := 0 to FOwned.Count - 1 do
    TObject(FOwned[I]).Free;
  FOwned.Free;
  inherited Destroy;
end;

procedure TTalker.Again(const AReplies: array of TReply);
begin
  Service.Free;
  Service := TFakeService.Create(AReplies);
  With_.Origin := Service.Origin;
end;

function TTalker.Own(AData: TObject): TObject;
begin
  FOwned.Add(AData);
  Result := AData;
end;

function TTalker.Ask(const ARequest: String; AAttached: TJSONArray): String;
var
  E: TAiEvent;
  Until_, Stop: QWord;
begin
  Result := '';
  Bad := '';
  Until_ := GetTickCount64 + 60000;
  Stop := GetTickCount64 + QWord(StopAfter);
  Assistant.Ask(ARequest, AAttached, FFiles, With_);
  while GetTickCount64 < Until_ do
  begin
    if (StopAfter > 0) and (GetTickCount64 > Stop) then
      Assistant.Stop;
    if not Assistant.Take(E) then
    begin
      Sleep(5);
      Continue;
    end;
    if Result <> '' then
      Result := Result + ' ';
    case E.Kind of
      aeStep: Result := Result + 'step[' + E.Words + ']';
      aeWords: Result := Result + 'words[' + E.Words + ']';
      aeUsage: Result := Result + 'usage';
      aeBad:
        begin
          Result := Result + 'bad';
          Bad := E.Words;
        end;
      aeAsk:
        begin
          Result := Result + 'ask[' + E.Words + ']';
          if StopAtAsk then
            Assistant.Stop
          else
            Assistant.Answer(Yes);
        end;
      aeEnd:
        begin
          case E.Finish of
            afDone: Result := Result + 'end:afDone';
            afErrors: Result := Result + 'end:afErrors';
            afStopped: Result := Result + 'end:afStopped';
            afFailed: Result := Result + 'end:afFailed';
          end;
          if E.Back then
            Result := Result + ' back'
          else if E.Words <> '' then
            Result := Result + '(' + E.Words + ')';
          Assistant.StopAndWait;
          Exit;
        end;
    end;
  end;
  Result := Result + ' and it did not end';
end;

function TTalker.Sent(AIndex: Integer): TJSONObject;
var
  S: String;
begin
  S := Service.Request(AIndex);
  Result := TJSONObject(Own(GetJSON(Copy(S, Pos(#13#10#13#10, S) + 4, MaxInt))));
end;

function TTalker.Messages: Integer;
var
  O: TJSONObject;
begin
  O := Assistant.AsJson;
  Result := O.Arrays['messages'].Count;
  O.Free;
end;
