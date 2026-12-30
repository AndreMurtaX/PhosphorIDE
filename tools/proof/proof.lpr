program proof;
{ THE PROOF OF THE ASSISTANT: requests in Portuguese, to the real AI. It costs money, so no
  build and no CI runs it: only a person who says so.

      proof <phosphor> <folder for the results> <requests.json> <US$ ceiling> [id,id]

  It is the assistant of the editor with no window: the same draft, the same copy, the same
  three attempts. The key is the one that the editor keeps in the keyring, and it goes to no
  file. check.py then runs what the AI left. }
{$mode objfpc}{$H+}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, Classes, fpjson, jsonparser, FileUtil,
  uaiservices, uaiclient, uaidraft, uaiassistant, uaikeys, utextfile;

type
  TNothing = class
    function Text(const APath: String; out AText: String): Boolean;
  end;

function TNothing.Text(const APath: String; out AText: String): Boolean;
begin
  AText := '';
  Result := APath = '';
end;

procedure Save(const AName, AText: String);
var
  F: TFileStream;
begin
  F := TFileStream.Create(AName, fmCreate);
  if AText <> '' then F.WriteBuffer(AText[1], Length(AText));
  F.Free;
end;

var
  Reader: TNothing;
  Key, Out_, Log, Final, Path: String;
  Ceiling, Spent: Double;
  List: TJSONArray;
  R, O: TJSONObject;
  I, J, Bads: Integer;
  A: TAiAssistant;
  W: TAiSettings;
  Files: TAiSources;
  E: TAiEvent;
  T: QWord;
  C: TAiChanges;
  Src: TStringList;
  Summary: TStringList;
  How: String;
begin
  if not ReadSecret(KeyName('Anthropic'), Key) then
  begin
    WriteLn('no key of the Phosphor IDE in the keyring');
    Halt(2);
  end;
  Out_ := IncludeTrailingPathDelimiter(ExpandFileName(ParamStr(2)));
  ForceDirectories(Out_);
  Val(ParamStr(4), Ceiling, I);
  Src := TStringList.Create;
  Src.LoadFromFile(ParamStr(3));
  List := TJSONArray(GetJSON(Src.Text));
  Reader := TNothing.Create;
  Summary := TStringList.Create;
  Spent := 0;
  for I := 0 to List.Count - 1 do
  begin
    R := List.Objects[I];
    if (ParamStr(5) <> '') and (Pos(',' + R.Strings['id'] + ',', ',' + ParamStr(5) + ',') = 0) then Continue;
    if Spent >= Ceiling then
    begin
      WriteLn('CEILING reached: ', Spent:0:2);
      Break;
    end;
    SetLength(Files, 1);
    Files[0] := Default(TAiSource);
    Files[0].Text := R.Get('start', '');
    W := Default(TAiSettings);
    W.Model := ClaudeModel(0);
    W.Key := Key;
    W.Origin := '';
    W.Limit := 3;
    W.Host := ParamStr(1);
    W.Confines := True;
    W.Looks := True;
    W.Copies := Out_ + 'copies';
    W.Seconds := 10;
    A := TAiAssistant.Create(TAiDraft.Create(@Reader.Text));
    Log := 'REQUEST ' + R.Strings['ask'] + LineEnding;
    Bads := 0;
    How := 'no end';
    T := GetTickCount64;
    A.Ask(R.Strings['ask'], nil, Files, W);
    while GetTickCount64 - T < 900000 do
    begin
      if Spent + A.Cost > Ceiling then A.Stop;
      if not A.Take(E) then begin Sleep(20); Continue; end;
      case E.Kind of
        aeStep: Log := Log + '[step] ' + E.Words + LineEnding;
        aeWords: Log := Log + E.Words + LineEnding;
        aeBad: begin Inc(Bads); Log := Log + '[bad] ' + E.Words + LineEnding; end;
        aeAsk: begin Log := Log + '[asks] ' + E.Words + LineEnding; A.Answer(False); end;
        aeEnd: begin WriteStr(How, E.Finish); How := How + ' ' + E.Words; Break; end;
      end;
    end;
    A.StopAndWait;
    Spent := Spent + A.Cost;
    Path := Out_ + R.Strings['id'];
    Final := Files[0].Text;
    C := A.Draft.Changes;
    for J := 0 to High(C) do
      if C[J].Path = UnnamedProgram then Final := C[J].New
      else Log := Log + '[other file] ' + C[J].Path + LineEnding;
    Save(Path + '.bas', Final);
    Save(Path + '.log', Log + '[end] ' + How + LineEnding);
    O := A.AsJson;
    Save(Path + '.json', O.AsJSON);
    O.Free;
    Summary.Add(Format('%s'#9'%s'#9'bad %d'#9'US$ %.3f'#9'%d s', [R.Strings['id'], Trim(How), Bads, A.Cost, (GetTickCount64 - T) div 1000]));
    WriteLn(Summary[Summary.Count - 1]);
    Flush(Output);
    A.Free;
  end;
  Wipe(Key);
  Summary.Add(Format('TOTAL US$ %.3f', [Spent]));
  WriteLn(Summary[Summary.Count - 1]);
  Summary.SaveToFile(Out_ + 'summary.txt');
  Summary.Free;
  Reader.Free;
  List.Free;
  Src.Free;
end.
