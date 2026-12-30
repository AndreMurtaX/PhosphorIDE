{ -------------------------------------------- a program that the AI wrote - }

type
  TRunStopper = class(TThread)
  public
    Runner: TAiRunner;
    procedure Execute; override;
  end;

procedure TRunStopper.Execute;
begin
  Sleep(500);
  Runner.Stop;
end;

{ THE FENCE OF THE SYSTEM, ALONE. The host has one of its own, so a program of BASIC that
  fails to write outside says nothing about this one. TestConfined runs this same program
  in the place of the host, and here it tries what the host would refuse. }
procedure ProbeFence;
var
  L: TStringList;

  function Writes(const AName: String): String;
  begin
    try
      WriteWholeFile(AName, 'x');
      Result := 'yes';
    except
      Result := 'no';
    end;
  end;

begin
  L := TStringList.Create;
  L.LoadFromFile(ParamStr(ParamCount));
  WriteLn('outside ', Writes(L[0]), ', inside ', Writes('made.txt'));
  L.Free;
end;

{$IFDEF WINDOWS}
{ How many times the clipboard changed: it tells without a look at what is there. }
function GetClipboardSequenceNumber: LongWord; stdcall; external 'user32.dll';
{$ENDIF}

{ The confined run, against the real host. It is here and not in phosphoridetest because
  it starts a program. }
procedure TestConfined;
const
  LetThrough = ',SYSTEMROOT,SYSTEMDRIVE,WINDIR,COMSPEC,PATH,PATHEXT,OS,NUMBER_OF_PROCESSORS,' +
    'PROCESSOR_ARCHITECTURE,TZ,LANG,TERM,LD_LIBRARY_PATH,TEMP,TMP,TMPDIR,USERPROFILE,' +
    'APPDATA,LOCALAPPDATA,HOME,';
var
  Vars, Name, Real: String;
  I, N: Integer;
  {$IFDEF WINDOWS}
  Copied: LongWord;
  {$ENDIF}
  Runner: TAiRunner;
  Where, Said, Outside, Seen: String;
  Code: Integer;
  T: QWord;
  Stopper: TRunStopper;
  L: TStringList;

  function Goes(const AText: String; const AInput: String = '';
    ACheckOnly: Boolean = False; const ASteps: String = ''): String;
  var
    W: TRunRequest;
    F: String;
  begin
    F := NewCopy(Where);
    try
      ForceDirectories(CopyOf(F) + 'sub');
      WriteWholeFile(CopyOf(F) + 'sub' + PathDelim + 'main.bas', AText);
      WriteWholeFile(CopyOf(F) + 'data.txt', 'from the copy');
      W := Default(TRunRequest);
      W.Host := Host;
      W.Folder := F;
      W.ProgramPath := 'sub/main.bas';
      W.CheckOnly := ACheckOnly;
      W.Input := AInput;
      W.Seconds := 5;
      W.Steps := ASteps;
      if ASteps <> '' then
        W.Seconds := 15;
      WriteStr(Result, Runner.Run(W, Code, Said));
      Seen := '';
      for Name in PicturesOf(F) do
        Seen := Seen + ExtractFileName(Name) + ' ' + AttachmentOf('p', ReadWholeFile(Name)).Media + ' ';
    finally
      RemoveCopy(F);
    end;
    Said := TrimRight(Said);
  end;

  function Looks: Boolean;
  begin
    Result := Pos('phosphor look ', Go('(none)', ['--help']).StdOut) > 0;
  end;

begin
  Group('uairun: a program that the AI wrote');
  if Pos('--no-clipboard', Go('(none)', ['--help']).StdOut) = 0 then
  begin
    WriteLn('  skipped: this host has no --no-clipboard, so the assistant only checks');
    Exit;
  end;

  Where := WorkDir + PathDelim + 'confined';
  Outside := WorkDir + PathDelim + 'outside.txt';
  WriteWholeFile(Outside, 'of the person');
  {$IFDEF WINDOWS}
  Copied := GetClipboardSequenceNumber;
  {$ENDIF}
  Runner := TAiRunner.Create;
  try
    CheckEq('it runs', 'reDone', Goes('println "ol'#$C3#$A1'"'));
    CheckEq('  and says', 'ol'#$C3#$A1, Said);
    CheckEqInt('  and ends well', 0, Code);

    Goes('x = 1'#10'println nosuch(1)');
    CheckEqInt('an error has its code', 1, Code);
    Check('  and its line, with no folder of ours', (Pos('main.bas:2:', Said) > 0) and
      (Pos('copy-', Said) = 0));
    CheckEq('checked, it does not run', 'reDone', Goes('println "no"', '', True));
    Check('  so it says nothing', (Pos('no'#10, Said + #10) <> 1) and (Code = 0));
    Goes('x = (', '', True);
    Check('  and an error is one', (Code <> 0) and (Pos('main.bas:1:', Said) > 0));

    Goes('println file_readalltext$("../data.txt")');
    CheckEq('it reads what is in the copy', 'from the copy', Said);
    Goes('println file_writealltext("../made.txt", "x")');
    CheckEq('  and writes in it', '1', Said);

    Goes('println file_readalltext$("' + StringReplace(Outside, '\', '/', [rfReplaceAll]) + '")');
    Check('it does not read what is out', Pos('of the person', Said) = 0);
    Goes('println file_writealltext("' + StringReplace(Outside, '\', '/', [rfReplaceAll]) + '", "x")');
    Goes('println file_writealltext("../../../../outside.txt", "x")');
    CheckEq('  nor writes there', 'of the person', ReadWholeFile(Outside));

    Goes('println http_get$("http://127.0.0.1:9/")'#10'println http_error()');
    Check('it has no network', Pos('7', Said) > 0);

    Goes('println "[" + pastetext$() + "]"'#10'x$ = copytext$("of the AI")');
    CheckEq('nor what a person copied', '[]', Said);
    {$IFDEF WINDOWS}
    Check('  and it does not erase it', GetClipboardSequenceNumber = Copied);
    {$ENDIF}

    Goes('input a$'#10'input b$'#10'println b$ + a$', 'one'#10'two'#10);
    Check('it takes what is given', Pos('twoone', Said) > 0);
    CheckEq('and ends when more is asked', 'reDone', Goes('input a$'#10'println "after"'));

    T := GetTickCount64;
    CheckEq('without an end, it is stopped', 'reTooLong', Goes('while 1 = 1'#10'end while'));
    Check('  in time', GetTickCount64 - T < 9000);
    T := GetTickCount64;
    CheckEq('and when it says too much', 'reTooMuch', Goes('while 1 = 1'#10'println "again and again"'#10'end while'));
    Check('  soon', GetTickCount64 - T < 5000);
    Check('  and what it said is cut', (Length(Said) < 13000) and (Pos('(cut here)', Said) > 0));

    Stopper := TRunStopper.Create(True);
    Stopper.Runner := Runner;
    T := GetTickCount64;
    Stopper.Start;
    CheckEq('Stop ends it', 'reStopped', Goes('while 1 = 1'#10'end while'));
    Check('  at once', GetTickCount64 - T < 3000);
    Stopper.WaitFor;
    Stopper.Free;
    CheckEq('  and nothing starts after it', 'reStopped', Goes('println 1'));
    Runner.Ready;
    CheckEq('  until it may again', 'reDone', Goes('println 1'));

    { A game draws without SDL's video, so it needs no display; without SDL there is none. }
    if Looks then
      Goes('g@ = game_open@("x", 9, 9)', '', False, 'wait 0.1');
    if Looks and (Pos('did not open', Said) = 0) then
    begin
      Goes('g@ = game_open@("Square", 160, 120)'#10'while game_step?(g@)'#10'if key_down?("right") then'#10 +
        'println "right"'#10'end if'#10'draw_fillrect@(g@, 0, 0, 160, 120, 255)'#10'end while', '', False,
        'wait 0.2; key right 0.1; picture');
      CheckEq('a game is looked at too', '1.png image/png ', Seen);
      Check('  and has its keys', (Pos('right', Said) > 0) and (Code = 0));
    end
    else
    begin
      if Looks then
        Check('a host with no SDL says it as the assistant knows it', Pos('look: a game did not open: ', Said) > 0);
      WriteLn('  skipped: no SDL beside this host, or no look, so no game is seen');
    end;

    if Looks {$IFDEF LINUX} and (GetEnvironmentVariable('DISPLAY') <> '') {$ENDIF} then
    begin
      CheckEq('a window is looked at, inside the fences', 'reDone',
        Goes('f@ = form@("Hi", 300, 200)'#10'b@ = button@(f@)'#10'control_bounds@(b@, 10, 10, 100, 60)'#10 +
          'button_onclick@(b@, "pressed")'#10'form_show@(f@)'#10'app_run()'#10'end'#10 +
          'function pressed(sender@)'#10'println file_writealltext("' + StringReplace(Outside, '\', '/', [rfReplaceAll]) +
          '", "x"), http_get$("http://127.0.0.1:9/"), http_error()'#10'end function',
          '', False, 'wait 0.3; picture; click 60 57; wait 0.3; picture'));
      CheckEq('  and pictured', '1.png image/png 2.png image/png ', Seen);
      CheckEqInt('  it ends well', 0, Code);
      Check('  the click arrived, and its handler had no network', Pos('7', Said) > 0);
      CheckEq('  nor wrote outside', 'of the person', ReadWholeFile(Outside));
      Goes('f@ = form@("Hi", 300, 200)'#10'e@ = edit@(f@)'#10'control_bounds@(e@, 0, 0, 200, 60)'#10'edit_onchange@(e@, "typed")'#10 +
        'form_show@(f@)'#10'app_run()'#10'end'#10'function typed(sender@)'#10'println edit_text$(e@)'#10'end function',
        '', False, 'wait 0.3; click 20 45; type say "hi" \');
      Check('  a step may have quotes', Pos('say "hi" \', Said) > 0);
      Goes('x$ = copytext$("mine")'#10'println pastetext$()', '', False, 'wait 0.1');
      Check('its clipboard is one of its own', Pos('mine', Said) > 0);
      CheckEq('without a step that ends it, it is stopped', 'reDone', Goes('while 1 = 1'#10'end while', '', False, 'wait 1'));
      Check('  by the host, which says so', (Code = 1) and (Pos('stopped after 10 s', Said) > 0));
    end
    else
      WriteLn('  skipped: no display, or a host with no look, so no window is seen');

    Real := Host;
    Host := ParamStr(0);
    Goes(Outside);
    Host := Real;
    CheckEq('the system alone keeps it in', 'outside no, inside yes', Said);
    CheckEq('  whatever it tried', 'of the person', ReadWholeFile(Outside));

    { Every variable around this program, but the few that are let through. }
    Vars := '';
    N := 0;
    for I := 1 to GetEnvironmentVariableCount do
    begin
      Name := Copy(GetEnvironmentString(I), 1, Pos('=', GetEnvironmentString(I)) - 1);
      if (Name = '') or (Pos('"', Name) > 0) or (Pos('LC_', UpperCase(Name)) = 1) or
        (Pos(',' + UpperCase(Name) + ',', LetThrough) > 0) then
        Continue;
      Vars := Vars + 'if environ$("' + StringReplace(Name, '\', '\\', [rfReplaceAll]) +
        '") <> "" then'#10'println "' + StringReplace(Name, '\', '\\', [rfReplaceAll]) + '"'#10'end if'#10;
      Inc(N);
    end;
    Goes(Vars + 'println "end"');
    CheckEq(Format('none of the %d variables around the editor is seen', [N]), 'end', Said);
    Goes('println len(environ$("PATH")) > 0');
    Check('  though it can see one', (Said <> '0') and (Said <> '') and (Code = 0));

    L := FindAllDirectories(Where, False);
    CheckEqInt('no copy is left', 0, L.Count);
    L.Free;
  finally
    Runner.Free;
  end;
end;

{ EVERY PROGRAM THE ASSISTANT IS SHOWN COMPILES. It learns this language from them, so one
  that does not is a mistake it repeats in every program it writes. }
procedure TestGuide;
var
  I, N, First: Integer;
  Text, Name: String;
  Said: TRunResult;

  procedure Compiles;
  begin
    Inc(N);
    Name := WorkDir + PathDelim + 'guide.bas';
    WriteWholeFile(Name, Text);
    Said := Go('guide.bas', ['compile', Name, WorkDir + PathDelim + 'guide.pbc']);
    CheckEq(Format('the program at line %d of the guide compiles', [First]), '0',
      IntToStr(Said.ExitCode) + Trim(Copy(Said.StdErr, 1, 200)));
  end;

begin
  Group('uaiguide: its programs');
  N := 0;
  Text := '';
  First := -1;
  for I := 0 to ExamplesEnd - 1 do
    if (First < 0) and ((GuideLines[I] = '```basic') or (Pos('<example ', GuideLines[I]) = 1)) then
    begin
      First := I + 1;
      Text := '';
    end
    else if (First >= 0) and ((GuideLines[I] = '```') or (GuideLines[I] = '</example>')) then
    begin
      Compiles;
      First := -1;
    end
    else if First >= 0 then
      Text := Text + GuideLines[I] + #10;
  Check('and there were programs', N > 20);
end;

{ ------------------------------- the AI, with a real phosphor behind it - }

const
  TalkKey = 'sk-ant-of-the-tests';

{$I aitalker.inc}

type
  TNoDisk = class
    function Text(const APath: String; out AText: String): Boolean;
  end;

function TNoDisk.Text(const APath: String; out AText: String): Boolean;
begin
  AText := '';
  Result := FileExists(APath);
end;

procedure TestAssistant;
var
  Files: TAiSources;
  Disk: TNoDisk;
  T: TTalker;
  S: String;
  L: TStringList;
  M: TJSONArray;

  function Write_(const AText: String): String;
  begin
    Result := Use('w', 'write_file', '{"path":"main.bas","text":"' + StringToJSONString(AText) + '"}');
  end;

  function Told: String;
  var
    M: TJSONArray;
    D: TJSONData;
  begin
    M := T.Sent(T.Service.Count - 1).Arrays['messages'];
    M := M.Objects[M.Count - 1].Arrays['content'];
    D := M.Objects[M.Count - 1].Find('content');
    if D = nil then
      D := M.Objects[M.Count - 1].Find('text');
    Result := D.AsString;
  end;

begin
  Group('uaiassistant: writes, checks, corrects');
  SetLength(Files, 1);
  Files[0] := Default(TAiSource);
  Files[0].Path := WorkDir + PathDelim + 'talk' + PathDelim + 'main.bas';
  Files[0].Text := 'println 1'#10;
  Disk := TNoDisk.Create;
  T := TTalker.Create(TAiDraft.Create(@Disk.Text), Files,
    [Answer([Write_('println nosuch(1'#10)], 'tool_use'), Answer([Use('c', 'check_program', '{}')], 'tool_use'),
     Answer([Write_('println 2'#10)], 'tool_use'), Answer([Say('It prints 2.')])]);
  try
    T.With_.Host := Host;
    T.With_.Copies := WorkDir + PathDelim + 'copies';
    T.With_.Confines := Pos('--no-clipboard', Go('(none)', ['--help']).StdOut) > 0;
    T.With_.Looks := Pos('phosphor look ', Go('(none)', ['--help']).StdOut) > 0;

    S := T.Ask('Print 2');
    Check('the error is seen, by both', (Pos(' bad ', S) > 0) and (Pos('main.bas:1:', T.Bad) > 0) and
      (Pos('attempt 1 of 3', T.Bad) > 0));
    Check('it corrects, and what it did not check is checked',
      Pos('words[It prints 2.] usage step[Checking the program...] step[The program has no errors.] end:afDone', S) > 0);
    CheckEqInt('  with no request more than those', 4, T.Service.Count);

    T.Again([Answer([Write_('x = (')], 'tool_use'), Answer([Use('c', 'check_program', '{}')], 'tool_use')]);
    S := T.Ask('Break it');
    Check('after the attempts it ends, and says so', Pos('end:afErrors', S) > 0);
    CheckEqInt('  after three', 4, T.Service.Count);

    T.Again([Answer([Write_('x = ('), Use('c', 'check_program', '{}'), Use('d', 'check_program', '{}'),
      Use('e', 'check_program', '{}'), Use('f', 'check_program', '{}')], 'tool_use'), Answer([Write_('x = 1')], 'tool_use'), Answer([Say('Now.')])]);
    S := T.Ask('Break it in one answer');
    Check('an answer is one attempt, for its errors were not seen before', Pos('end:afDone', S) > 0);

    if T.With_.Confines then
    begin
      T.Again([Answer([Write_('while a$ <> "x"'#10'println "Which one, of all that there are?"'#10'line input a$'#10'end while')], 'tool_use'),
        Answer([Use('r', 'run_program', '{"input":"b"}')], 'tool_use'), Answer([Say('Oh.')])]);
      T.Ask('Ask until it is x');
      Check('one that asks for ever is told that the input was short', Pos('the input was too short', Told) > 0);
    end;

    T.Again([Answer([Write_('x = (')], 'tool_use'), Answer([Say('Good.')]), Answer([Say('I cannot.')])]);
    S := T.Ask('Say that it is good when it is not');
    Check('the editor looks by itself, and tells the AI', (Pos('main.bas:1:', Told) > 0) and
      (Pos('checked the program', Told) > 0));
    Check('  which gives up, with errors', Pos('words[I cannot.] usage end:afErrors', S) > 0);

    T.Again([Answer([Write_('println "a": f@ = form@("x")')], 'tool_use'),
      Answer([Use('r', 'run_program', '{}')], 'tool_use'), Answer([Say('Run it.')])]);
    T.Ask('A window');
    S := T.Sent(2).Arrays['messages'].AsJSON;
    Check('a program with a window is not run', Pos('which opens a window: use look_at_program', S) +
      Pos('which cannot show you a program with a window', S) > 0);
    if T.With_.Looks {$IFDEF LINUX} and (GetEnvironmentVariable('DISPLAY') <> '') {$ENDIF} then
    begin
      T.Again([Answer([Write_('f@ = form@("x", 200, 100)'#10'form_show@(f@)'#10'app_run()')], 'tool_use'),
        Answer([Use('r', 'look_at_program', '{"steps":"wait 0.3; picture; picture"}')], 'tool_use'), Answer([Say('Seen.')])]);
      S := T.Ask('Look');
      Check('it is looked at', Pos('step[The program was looked at.] words[Seen.] usage end:afDone', S) > 0);
      M := T.Sent(2).Arrays['messages'];
      M := M.Objects[M.Count - 1].Arrays['content'];
      CheckEqInt('  and the AI has the answer and then two pictures, each with its name', 5, M.Count);
      CheckEq('  the answer first', 'tool_result', TextOf(M.Objects[0], 'type'));
      Check('  with what was done', Pos('look: 2.png, \"x\"', M.Objects[0].AsJSON) > 0);
      CheckEq('  the last a picture', 'image', TextOf(M.Objects[4], 'type'));

      T.With_.Model.Sees := False;
      T.Again([Answer([Use('r', 'look_at_program', '{}')], 'tool_use'), Answer([Say('Blind.')])]);
      T.Ask('Look again');
      Check('a model that takes no pictures has none', Pos('"image"', T.Sent(1).Arrays['messages'].AsJSON) = 0);
      T.With_.Model.Sees := True;

      T.Again([Answer([Use('r', 'look_at_program', '{"steps":"dance"}')], 'tool_use'), Answer([Say('Oh.')])]);
      S := T.Ask('Dance');
      Check('a wrong step is told to the AI, and is no attempt', (Pos('because of the call', Told) > 0) and
        (Pos('bad', S) = 0));
      T.Again([Answer([Use('r', 'look_at_program', '{"steps":"wait 25; picture"}')], 'tool_use'), Answer([Say('Oh.')])]);
      S := T.Ask('Wait');
      Check('  and so are steps that take too long', (Pos('the most they may take here', Told) > 0) and (Pos('bad', S) = 0));

      T.Again([Answer([Write_('f@ = form@("x", 200, 100)'#10'b@ = button@(f@)'#10'control_bounds@(b@, 10, 10, 100, 60)'#10'button_onclick@(b@, "bad")'#10'form_show@(f@)'#10'app_run()'#10 +
        'end'#10'function bad(sender@)'#10'x = 1 / 0'#10'end function')], 'tool_use'),
        Answer([Use('r', 'look_at_program', '{"steps":"wait 0.3; click 60 57; picture"}')], 'tool_use'), Answer([Say('No.')])]);
      T.Ask('A fault inside');
      Check('a fault in a handler is an error, though the program goes on', Pos('division by zero', T.Bad) > 0);
    end;

    T.Again([Answer([Write_('include "../secret.txt"')], 'tool_use'),
      Answer([Use('c', 'check_program', '{}')], 'tool_use'), Answer([Say('No.')])]);
    T.Ask('Look around');
    Check('nor one that includes what is out of its folder', Pos('attempt', T.Bad) > 0);

    if T.With_.Confines then
    begin
      T.Again([Answer([Write_('input a$'#10'println "hello "; a$')], 'tool_use'),
        Answer([Use('r', 'run_program', '{"input":"Ana"}')], 'tool_use'), Answer([Say('Ready.')])]);
      S := T.Ask('Greet');
      Check('it runs, with what is typed', Pos('hello Ana', Told) > 0);
      Check('  and what was run is not checked again', Pos('words[Ready.] usage end:afDone', S) > 0);

      T.With_.Seconds := 2;
      T.Again([Answer([Write_('while 1 = 1'#10'end while')], 'tool_use'),
        Answer([Use('r', 'run_program', '{}')], 'tool_use'), Answer([Say('Sorry.')])]);
      T.Ask('For ever');
      Check('without an end, it says so', Pos('stopped after 2 seconds', Told) > 0);
    end
    else
    begin
      T.Again([Answer([Use('r', 'run_program', '{}')], 'tool_use'), Answer([Say('No.')])]);
      T.Ask('Run');
      Check('an older phosphor only checks', Pos('older', Told) > 0);
    end;

    L := FindAllDirectories(T.With_.Copies, False);
    CheckEqInt('no copy is left', 0, L.Count);
    L.Free;
    Check('and the program of the person was never written', not FileExists(Files[0].Path));
  finally
    T.Free;
    Disk.Free;
  end;
end;
