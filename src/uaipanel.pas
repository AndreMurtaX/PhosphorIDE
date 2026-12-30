unit uaipanel;

{ THE ASSISTANT BESIDE THE EDITOR. Each program has its own conversation, which goes on while
  the person looks at another tab. What the AI writes waits here until it is accepted, and
  then it goes through the editor, where Ctrl+Z takes it back. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Controls, Graphics, StdCtrls, ExtCtrls, Dialogs, LCLType,
  SynEditHighlighter,
  uphosphorsettings, ueditordoc, uphosphorprogram, uaiservices, uaidraft, uaiassistant,
  uaitalk, uaiattach, uaitalkview;

type
  { What the panel asks of the window. }
  TAiWindow = record
    Settings: TPhosphorSettings;
    Highlighter: TSynCustomHighlighter;
    { The document of a file, or nil when it is in no tab. }
    DocOf: function(const APath: String): TEditorDoc of object;
    OpenText: TOpenTextFunc;
    OpenFile: procedure(const APath: String) of object;
    { Asks for a name when it has none. False: it was not saved. }
    SaveDoc: function(ADoc: TEditorDoc): Boolean of object;
    { Without a question. }
    CloseDoc: procedure(ADoc: TEditorDoc) of object;
    Host: function: String of object;
  end;

  TAcceptedSet = array of TAiChange;

  { The conversation of one program. }
  TAiSession = class
  public
    Path: String;              // '' while it has no name
    Doc: TEditorDoc;           // only then
    Files: array of String;    // the program and what it includes
    Assistant: TAiAssistant;
    Talk: TTalk;
    Accepted: array of TAcceptedSet;
    Attached: TAttachments;
    Typed: String;             // what was in the box when another one was shown
    Asked: String;             // the request that is being worked on
    AskedWith: TAttachments;
    From: Integer;             // where it begins in Talk; -1: it was read from a record
    Question: String;          // the file it asks for
    Stepping: Boolean;         // the last thing in Talk is a step
    MayGoOn: Boolean;          // it was stopped, or failed
    Service: TServiceKind;     // the one that is working on the request
    Chosen: Boolean;           // begun with New: it stands though a program includes the file
    Network: Boolean;
    Running: Boolean;
    destructor Destroy; override;
    function Name: String;
  end;

  TAssistantPanel = class(TPanel)
  private
    FWindow: TAiWindow;
    FSessions: TList;
    FNow: TAiSession;
    FActive: TEditorDoc;
    FModel: TModelInfo;
    FHostAsked: String;
    FConfines, FLooks, FBusy: Boolean;
    FTimer: TTimer;
    FTitle, FCost, FQuestion, FWaiting, FWith: TLabel;
    FNew, FYes, FNo, FSee, FAccept, FDiscard, FAcceptAll, FDiscardAll, FUndo, FAttach,
      FClearWith, FSettings, FSend: TButton;
    FView: TTalkView;
    FAsk, FChanges, FWithRow: TPanel;
    FList: TListBox;
    FBox: TMemo;
    FOpen: TOpenDialog;
    FShownChanges: TAiChanges;
    function RowOf(AParent: TWinControl): TPanel;
    function ButtonIn(AParent: TWinControl; const ACaption: String; AClick: TNotifyEvent;
      ARight: Boolean = False): TButton;
    procedure Under(AControl, AAbove: TControl);
    procedure Over(AControl, ABelow: TControl);
    function ReadText(const APath: String; out AText: String): Boolean;
    function ScanOf(ASession: TAiSession): TProgramFiles;
    function SourcesOf(ASession: TAiSession): TAiSources;
    function SessionOf(ADoc: TEditorDoc; AMake: Boolean): TAiSession;
    procedure ShowSession(ASession: TAiSession);
    procedure ShowAll;
    procedure ShowChanges;
    procedure Say(ASession: TAiSession; const AWords: String);
    procedure Step(ASession: TAiSession; const AWords: String);
    procedure DropStep(ASession: TAiSession);
    procedure FindAsked(ASession: TAiSession);
    procedure Keep(ASession: TAiSession);
    function Records: String;
    function Confines: Boolean;
    procedure Ask(ASession: TAiSession; const AWords: String; const AWith: TAttachments);
    procedure TimerTick(Sender: TObject);
    procedure Happened(ASession: TAiSession; const E: TAiEvent);
    procedure Ended(ASession: TAiSession; const E: TAiEvent);
    procedure SendClick(Sender: TObject);
    procedure BoxKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure BoxChange(Sender: TObject);
    procedure AttachClick(Sender: TObject);
    procedure ClearWithClick(Sender: TObject);
    function PastePicture: Boolean;
    procedure SettingsClick(Sender: TObject);
    procedure NewClick(Sender: TObject);
    procedure YesClick(Sender: TObject);
    procedure NoClick(Sender: TObject);
    procedure SeeClick(Sender: TObject);
    procedure AcceptClick(Sender: TObject);
    procedure DiscardClick(Sender: TObject);
    procedure AcceptAllClick(Sender: TObject);
    procedure DiscardAllClick(Sender: TObject);
    procedure UndoClick(Sender: TObject);
    procedure ListClick(Sender: TObject);
    { False: the person did not want it, or it did not open. It says why. }
    function Place(ASession: TAiSession; const APath, AText: String): Boolean;
    procedure Accept(const APath: String);
    procedure Discard(const APath: String);
    procedure AcceptThem(ASession: TAiSession; const APath: String);
  public
    constructor Create(AOwner: TComponent; const AWindow: TAiWindow); reintroduce;
    destructor Destroy; override;
    { The window shows this one now. }
    procedure DocShown(ADoc: TEditorDoc);
    { It got a name. }
    procedure DocNamed(ADoc: TEditorDoc);
    { False: the person does not want to lose what waits here. }
    function MayClose(ADoc: TEditorDoc): Boolean;
    procedure DocClosed(ADoc: TEditorDoc);
    { ANew came in the place of AOld, which closes: what was being written goes with it. }
    procedure DocReplaced(AOld, ANew: TEditorDoc);
    function MayCloseAll: Boolean;
    { Something was said about it. }
    function Speaks(ADoc: TEditorDoc): Boolean;
    procedure SettingsChanged;
    { The caret goes to the box. }
    procedure Enter_;
    function InBox: Boolean;
    procedure ExplainSelection;
    procedure ChangeSelection;
    { AWords as the Problems pane has them. }
    procedure Fix(const AWords: String);
    { For --selftest. }
    function Report: String;
  end;

implementation

uses
  Forms, Clipbrd, fpjson, LazFileUtils, LazUTF8, uphosphorhost, uaiclient, uaikeys, uaidiff,
  uairun, uaiforms, utextfile;

resourcestring
  STitle = 'Assistant: %s';
  SNew = 'New';
  SNewHint = 'Another conversation, about the program in the tab that is open';
  SSend = 'Send';
  SStop = 'Stop';
  SAttach = 'Attach...';
  SAttachHint = 'A picture, a PDF or a text. A picture may also be pasted in the box';
  SClear = 'Remove';
  SBox = 'What should the program do? Enter sends, Shift+Enter begins another line.';
  SWelcome = 'Say what you want the program to do, or what to change in it. The assistant ' +
    'writes, checks and corrects in a copy. You see the differences, and nothing changes ' +
    'in your program before you accept.'#10#10 +
    'What goes to **%s**: your request, %s, the files it includes and what you attach. ' +
    'It asks you before it reads any other file. The use is charged by the service, on ' +
    'your key.';
  SWelcomeHere = 'Say what you want the program to do, or what to change in it. The assistant ' +
    'writes, checks and corrects in a copy. You see the differences, and nothing changes ' +
    'in your program before you accept.'#10#10 +
    'The model runs in this computer, and nothing goes out of it.';
  SThinking = 'Thinking...';
  SQuestion = 'May the assistant read %s? It goes to %s.';
  SAllow = 'Allow';
  SDeny = 'Do Not Allow';
  SAllowed = 'You allowed %s.';
  SDenied = 'You did not allow %s.';
  SStopped = 'Stopped. Send with the box empty to go on from here.';
  SErrors = 'The program still has errors. Say how to go on, or discard the changes.';
  SFailed = '%s'#10'Send with the box empty to try again.';
  SReady = 'Finished. The changes are below, waiting for you.';
  SWaiting = 'Changes in %d file(s), not accepted yet';
  SWaitingNone = 'The last changes were accepted';
  SSee = 'See...';
  SAccept = 'Accept';
  SDiscard = 'Discard';
  SAcceptAll = 'Accept All';
  SDiscardAll = 'Discard All';
  SUndo = 'Undo';
  SUndoHint = 'Takes back the last changes that were accepted';
  SAccepted = 'Accepted: %s';
  SDiscarded = 'Discarded: %s';
  SUndone = 'Undone: %s';
  SMoved = 'You changed the same part of %s after the assistant did. Accept its version, and lose yours in that part?';
  SExists = 'There is a file %s now. Put the one of the assistant in its place?';
  SNotSaved = '%s could not be changed: %s';
  SNotUndone = '%s changed after that, in the same part, so it stays as it is.';
  SNoTab = 'it did not open';
  SNoFolder = 'its folder could not be made';
  SInTab = '%s has the changes in its tab, and could not be saved.';
  SOnDisk = 'Another program changed %s after it was opened here. Save the text of the tab over it, and lose what that program wrote?';
  SOthers = 'Another program changed %s after it was accepted, so the file stays.';
  SNotTaken = '%s stays as it was.';
  SForgotten = 'The conversation that %s had was forgotten: this program has its name now.';
  SNotUtf8 = '%s is not in UTF-8, so the assistant cannot read it. Save it in UTF-8 first.';
  SAskDiscard = 'Discard the changes of the assistant in %s?';
  SAskNew = 'Begin another conversation? This one is forgotten%s.';
  SAndChanges = ', with the changes that were not accepted';
  SAskClose = 'The assistant has changes in %s that were not accepted. Close, and lose them?';
  SAskWorking = 'The assistant is working on %s. Stop it and close?';
  SNoKey = 'The assistant needs a key of %s. Choose the service and write the key in the settings.';
  SExplain = 'Explain what these lines do, step by step and in plain words. Change nothing.';
  SChange = 'Change these lines: ';
  SLines = '%s, lines %d to %d:';
  SFix = 'Correct this error, and say what was wrong:';
  SFinishFirst = 'The assistant is working. Wait for it, or press Stop.';

const
  Title = 'PhosphorIDE';
  RunSeconds = 10;
  MostKeptFile = 50 * 1024 * 1024;

destructor TAiSession.Destroy;
begin
  Assistant.Free;
  Talk.Free;
  inherited Destroy;
end;

function TAiSession.Name: String;
begin
  if Path <> '' then
    Result := ExtractFileName(Path)
  else
    Result := Doc.FullDisplayName;
end;

{ ---- the look ---- }

{ THE PLACE OF EACH ONE IS SAID, and not left to Align, which puts back what was hidden
  where its old Top falls: the list came back below the buttons (2026-12-30). A control
  that is hidden takes no room in a chain of anchors. }
procedure TAssistantPanel.Under(AControl, AAbove: TControl);
begin
  AControl.AnchorParallel(akLeft, 0, AControl.Parent);
  AControl.AnchorParallel(akRight, 0, AControl.Parent);
  if AAbove = nil then
    AControl.AnchorParallel(akTop, 0, AControl.Parent)
  else
    AControl.AnchorToNeighbour(akTop, 0, AAbove);
end;

procedure TAssistantPanel.Over(AControl, ABelow: TControl);
begin
  AControl.Anchors := [akLeft, akRight, akBottom];
  AControl.AnchorParallel(akLeft, 0, AControl.Parent);
  AControl.AnchorParallel(akRight, 0, AControl.Parent);
  if ABelow = nil then
    AControl.AnchorParallel(akBottom, 0, AControl.Parent)
  else
    AControl.AnchorToNeighbour(akBottom, 0, ABelow);
end;

function TAssistantPanel.RowOf(AParent: TWinControl): TPanel;
begin
  Result := TPanel.Create(Self);
  Result.BevelOuter := bvNone;
  Result.Caption := '';
  Result.AutoSize := True;
  Result.Parent := AParent;
end;

function TAssistantPanel.ButtonIn(AParent: TWinControl; const ACaption: String;
  AClick: TNotifyEvent; ARight: Boolean): TButton;
var
  I: Integer;
  Before: TControl;
begin
  Result := TButton.Create(Self);
  Result.Caption := ACaption;
  Result.AutoSize := True;
  Result.BorderSpacing.Around := 2;
  Result.OnClick := AClick;
  Before := nil;
  for I := 0 to AParent.ControlCount - 1 do
    if (AParent.Controls[I] is TButton) and (akLeft in AParent.Controls[I].Anchors) then
      Before := AParent.Controls[I];
  Result.Parent := AParent;
  Result.AnchorParallel(akTop, 0, AParent);
  if ARight then
  begin
    Result.Anchors := [akTop, akRight];
    Result.AnchorParallel(akRight, 0, AParent);
  end
  else if Before = nil then
    Result.AnchorParallel(akLeft, 0, AParent)
  else
    Result.AnchorToNeighbour(akLeft, 0, Before);
end;

constructor TAssistantPanel.Create(AOwner: TComponent; const AWindow: TAiWindow);
var
  Row, First, Second: TPanel;

  function LabelIn(AParent: TWinControl): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.WordWrap := True;
    Result.ShowAccelChar := False;
    Result.BorderSpacing.Around := 4;
    Result.Parent := AParent;
  end;

  { What a row says, in the room that its buttons leave. }
  function WordsIn(ARow: TWinControl; ALeft, ARight: TControl): TLabel;
  begin
    Result := LabelIn(ARow);
    Result.AutoSize := False;
    Result.WordWrap := False;
    Result.Layout := tlCenter;
    Result.Height := 20;
    Result.Anchors := [akLeft, akTop, akRight, akBottom];
    if ALeft = nil then
      Result.AnchorParallel(akLeft, 0, ARow)
    else
      Result.AnchorToNeighbour(akLeft, 0, ALeft);
    Result.AnchorToNeighbour(akRight, 0, ARight);
    Result.AnchorParallel(akTop, 0, ARight);
    Result.AnchorParallel(akBottom, 0, ARight);
  end;

begin
  inherited Create(AOwner);
  FWindow := AWindow;
  FSessions := TList.Create;
  BevelOuter := bvNone;
  Caption := '';
  Constraints.MinWidth := 260;
  if not ModelFrom(FWindow.Settings.AssistantModel, FModel) then
    FModel := ClaudeModel(0);

  First := RowOf(Self);
  Under(First, nil);
  FNew := ButtonIn(First, SNew, @NewClick, True);
  FNew.Hint := SNewHint;
  FTitle := WordsIn(First, nil, FNew);

  FView := TTalkView.Create(Self);
  FView.Parent := Self;

  FAsk := RowOf(Self);
  FQuestion := LabelIn(FAsk);
  Under(FQuestion, nil);
  Row := RowOf(FAsk);
  Under(Row, FQuestion);
  FYes := ButtonIn(Row, SAllow, @YesClick);
  FNo := ButtonIn(Row, SDeny, @NoClick);

  FChanges := RowOf(Self);
  FWaiting := LabelIn(FChanges);
  Under(FWaiting, nil);
  FList := TListBox.Create(Self);
  FList.Height := 64;
  FList.BorderSpacing.Around := 2;
  FList.OnClick := @ListClick;
  FList.OnDblClick := @SeeClick;
  FList.Parent := FChanges;
  Under(FList, FWaiting);
  Second := RowOf(FChanges);
  Under(Second, FList);
  FSee := ButtonIn(Second, SSee, @SeeClick);
  FAccept := ButtonIn(Second, SAccept, @AcceptClick);
  FDiscard := ButtonIn(Second, SDiscard, @DiscardClick);
  Row := RowOf(FChanges);
  Under(Row, Second);
  FAcceptAll := ButtonIn(Row, SAcceptAll, @AcceptAllClick);
  FDiscardAll := ButtonIn(Row, SDiscardAll, @DiscardAllClick);
  FUndo := ButtonIn(Row, SUndo, @UndoClick);
  FUndo.Hint := SUndoHint;

  FWithRow := RowOf(Self);
  FClearWith := ButtonIn(FWithRow, SClear, @ClearWithClick, True);
  FWith := WordsIn(FWithRow, nil, FClearWith);

  FBox := TMemo.Create(Self);
  FBox.Height := 80;
  FBox.ScrollBars := ssAutoVertical;
  FBox.TextHint := SBox;
  FBox.Hint := SBox;
  FBox.BorderSpacing.Around := 2;
  FBox.OnKeyDown := @BoxKeyDown;
  FBox.OnChange := @BoxChange;
  FBox.Parent := Self;

  Row := RowOf(Self);
  FAttach := ButtonIn(Row, SAttach, @AttachClick);
  FAttach.Hint := SAttachHint;
  FSettings := ButtonIn(Row, '...', @SettingsClick);
  FSend := ButtonIn(Row, SSend, @SendClick, True);
  FCost := WordsIn(Row, FSettings, FSend);

  Over(Row, nil);
  Over(FBox, Row);
  Over(FWithRow, FBox);
  Over(FChanges, FWithRow);
  Over(FAsk, FChanges);
  Over(FView, FAsk);
  FView.AnchorToNeighbour(akTop, 0, First);
  FView.Anchors := [akLeft, akTop, akRight, akBottom];

  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 40;
  FTimer.OnTimer := @TimerTick;
  FOpen := TOpenDialog.Create(Self);
  FOpen.Options := [ofFileMustExist, ofAllowMultiSelect, ofEnableSizing, ofViewDetail];

  CleanCopies(Records + 'copies');
  SettingsChanged;
end;

destructor TAssistantPanel.Destroy;
var
  I: Integer;
  S: TAiSession;
  E: TAiEvent;
begin
  FTimer.Enabled := False;
  for I := 0 to FSessions.Count - 1 do
  begin
    S := TAiSession(FSessions[I]);
    S.Assistant.StopAndWait;
    if S.Running then
    begin
      { What it said last, and not that it is thinking. }
      E := Default(TAiEvent);
      while S.Assistant.Take(E) do
        if E.Kind = aeWords then
        begin
          DropStep(S);
          S.Talk.Add(spAssistant, E.Words);
        end;
      DropStep(S);
      S.Talk.Add(spEditor, SStopped);
    end;
    Keep(S);
    S.Free;
  end;
  FSessions.Free;
  inherited Destroy;
end;

procedure TAssistantPanel.SettingsChanged;
const
  Backs: array[Boolean] of TColor = (clWindow, $1E1E1E);
  Inks: array[Boolean] of TColor = (clWindowText, $E8E8E8);
begin
  FView.Dark := FWindow.Settings.DarkTheme;
  FView.Mono := FWindow.Settings.FontName;
  FBox.Color := Backs[FWindow.Settings.DarkTheme];
  FBox.Font.Color := Inks[FWindow.Settings.DarkTheme];
  FList.Color := FBox.Color;
  FList.Font.Color := FBox.Font.Color;
  FHostAsked := '';
  ShowAll;
end;

function TAssistantPanel.Records: String;
begin
  Result := ExtractFilePath(FWindow.Settings.FileName) + 'assistant' + PathDelim;
end;

{ ---- the programs ---- }

function TAssistantPanel.ReadText(const APath: String; out AText: String): Boolean;
var
  D: TEditorDoc;
begin
  AText := '';
  D := FWindow.DocOf(APath);
  Result := D <> nil;
  if Result then
  begin
    AText := D.WholeText;
    Exit;
  end;
  if not FileExistsUTF8(APath) or (FileSizeUtf8(APath) > MostKeptFile) then
    Exit;
  try
    AText := ReadWholeFile(APath);
    Result := True;
  except
    on E: Exception do
      Result := False;
  end;
end;

function TAssistantPanel.ScanOf(ASession: TAiSession): TProgramFiles;
var
  D: TEditorDoc;
  I: Integer;
begin
  Result := nil;
  ASession.Files := nil;
  if ASession.Path = '' then
    Exit;
  D := FWindow.DocOf(ASession.Path);
  if D <> nil then
    Result := ScanProgram(ASession.Path, D.Edit.Lines, FWindow.OpenText)
  else
    Result := ScanProgram(ASession.Path, nil, FWindow.OpenText);
  SetLength(ASession.Files, Length(Result));
  for I := 0 to High(Result) do
    ASession.Files[I] := Result[I].Path;
end;

function TAssistantPanel.SourcesOf(ASession: TAiSession): TAiSources;
var
  All: TProgramFiles;
  I: Integer;
begin
  Result := nil;
  All := ScanOf(ASession);
  if ASession.Path = '' then
  begin
    SetLength(Result, 1);
    Result[0] := Default(TAiSource);
    Result[0].Text := ASession.Doc.WholeText;
    Exit;
  end;
  SetLength(Result, Length(All));
  for I := 0 to High(All) do
  begin
    Result[I] := Default(TAiSource);
    Result[I].Path := All[I].Path;
    if FWindow.DocOf(All[I].Path) = nil then
      Result[I].Unread := OnAnotherComputer(ASession.Path, All[I].Path) or
        (FileSizeUtf8(All[I].Path) > uaidraft.MostText);
    if not Result[I].Unread and not ReadText(All[I].Path, Result[I].Text) then
      Result[I].Unread := True;
  end;
end;

function TAssistantPanel.SessionOf(ADoc: TEditorDoc; AMake: Boolean): TAiSession;
var
  I: Integer;
  S: TAiSession;
  O: TJSONObject;
  Said: TJSONData;
begin
  Result := nil;
  if ADoc = nil then
    Exit;
  for I := 0 to FSessions.Count - 1 do
  begin
    S := TAiSession(FSessions[I]);
    if (S.Path = '') and (S.Doc = ADoc) then
      Exit(S);
    if (S.Path <> '') and not ADoc.IsUntitled and
      (CompareFilenames(S.Path, ADoc.FileName) = 0) then
      Exit(S);
  end;
  if not AMake then
    Exit;
  Result := TAiSession.Create;
  if ADoc.IsUntitled then
    Result.Doc := ADoc
  else
    Result.Path := ADoc.FileName;
  Result.Assistant := TAiAssistant.Create(TAiDraft.Create(@ReadText));
  Result.Talk := TTalk.Create;
  Result.From := -1;
  FSessions.Add(Result);
  if Result.Path = '' then
    Exit;
  O := KeptTalk(Records, Result.Path);
  if O = nil then
    Exit;
  try
    Said := O.Find('talk', jtArray);
    if (Said <> nil) and Result.Assistant.FromJson(O) then
      Result.Talk.FromJson(TJSONArray(Said));
  finally
    O.Free;
  end;
end;

procedure TAssistantPanel.Keep(ASession: TAiSession);
var
  O: TJSONObject;
begin
  if (ASession.Path = '') or not ASession.Assistant.Begun or ASession.Assistant.Working then
    Exit;
  O := ASession.Assistant.AsJson;
  try
    O.Add('talk', ASession.Talk.AsJson);
    KeepTalk(Records, ASession.Path, O);
  finally
    O.Free;
  end;
end;

procedure TAssistantPanel.DocShown(ADoc: TEditorDoc);
var
  I: Integer;
  S: TAiSession;
begin
  FActive := ADoc;
  if FBusy or not Visible or (ADoc = nil) then
    Exit;
  { A file that the program includes is still the program. }
  S := SessionOf(ADoc, False);
  if (FNow <> nil) and (S <> FNow) and not ADoc.IsUntitled and
    ((S = nil) or ((S.Talk.Count = 0) and not S.Chosen and (Trim(S.Typed) = '') and (S.Attached = nil))) then
  begin
    ScanOf(FNow);
    for I := 1 to High(FNow.Files) do
      if CompareFilenames(FNow.Files[I], ADoc.FileName) = 0 then
        Exit;
  end;
  ShowSession(SessionOf(ADoc, True));
end;

procedure TAssistantPanel.ShowSession(ASession: TAiSession);
begin
  if ASession = FNow then
  begin
    ShowAll;
    Exit;
  end;
  if FNow <> nil then
    FNow.Typed := FBox.Text;
  FNow := ASession;
  if FNow <> nil then
  begin
    FBox.Text := FNow.Typed;
    FView.Talk := FNow.Talk;
  end
  else
  begin
    FBox.Text := '';
    FView.Talk := nil;
  end;
  ShowAll;
end;

procedure TAssistantPanel.DocNamed(ADoc: TEditorDoc);
var
  I, K: Integer;
  S, Old: TAiSession;
begin
  for I := 0 to FSessions.Count - 1 do
  begin
    S := TAiSession(FSessions[I]);
    if (S.Path <> '') or (S.Doc <> ADoc) or ADoc.IsUntitled then
      Continue;
    { The file that was there with this name had a conversation, and it is another one now. }
    { By the name, and not by the tab, which finds S again. }
    Old := nil;
    for K := 0 to FSessions.Count - 1 do
      if (TAiSession(FSessions[K]).Path <> '') and
        (CompareFilenames(TAiSession(FSessions[K]).Path, ADoc.FileName) = 0) then
        Old := TAiSession(FSessions[K]);
    if Old <> nil then
    begin
      if FNow = Old then
        ShowSession(nil);
      FSessions.Remove(Old);
      if Old.Talk.Count > 0 then
        Say(S, Format(SForgotten, [ExtractFileName(ADoc.FileName)]));
      Old.Free;
    end;
    S.Path := ADoc.FileName;
    S.Doc := nil;
    S.Assistant.Draft.Named(S.Path);
    Keep(S);
    Break;
  end;
  DocShown(FActive);
end;

function TAssistantPanel.MayClose(ADoc: TEditorDoc): Boolean;
var
  S: TAiSession;
begin
  Result := True;
  { The conversation of a program with a name stays, and is there when it opens again. }
  if (ADoc = nil) or not ADoc.IsUntitled then
    Exit;
  S := SessionOf(ADoc, False);
  if S = nil then
    Exit;
  if S.Running then
    Result := MessageDlg(Title, Format(SAskWorking, [S.Name]), mtConfirmation,
      [mbYes, mbNo], 0) = mrYes
  else if S.Assistant.Draft.Changes <> nil then
    Result := MessageDlg(Title, Format(SAskClose, [S.Name]), mtConfirmation,
      [mbYes, mbNo], 0) = mrYes;
end;

procedure TAssistantPanel.DocClosed(ADoc: TEditorDoc);
var
  I: Integer;
  S: TAiSession;
begin
  if FActive = ADoc then
    FActive := nil;
  for I := FSessions.Count - 1 downto 0 do
  begin
    S := TAiSession(FSessions[I]);
    if (S.Path <> '') or (S.Doc <> ADoc) then
      Continue;
    if FNow = S then
      ShowSession(nil);
    FSessions.Delete(I);
    S.Free;
  end;
end;

procedure TAssistantPanel.DocReplaced(AOld, ANew: TEditorDoc);
var
  S, T: TAiSession;
begin
  S := SessionOf(AOld, False);
  if S <> nil then
  begin
    if S = FNow then
      S.Typed := FBox.Text;
    if (Trim(S.Typed) <> '') or (S.Attached <> nil) then
    begin
      T := SessionOf(ANew, True);
      T.Typed := S.Typed;
      T.Attached := S.Attached;
      if T = FNow then
        FBox.Text := T.Typed;
    end;
  end;
  DocClosed(AOld);
  ShowAll;
end;

function TAssistantPanel.MayCloseAll: Boolean;
var
  I: Integer;
  S: TAiSession;
begin
  Result := True;
  for I := 0 to FSessions.Count - 1 do
  begin
    S := TAiSession(FSessions[I]);
    if S.Running then
      Result := MessageDlg(Title, Format(SAskWorking, [S.Name]), mtConfirmation,
        [mbYes, mbNo], 0) = mrYes
    else if S.Assistant.Draft.Changes <> nil then
      Result := MessageDlg(Title, Format(SAskClose, [S.Name]), mtConfirmation,
        [mbYes, mbNo], 0) = mrYes;
    if not Result then
      Exit;
  end;
end;

function TAssistantPanel.Speaks(ADoc: TEditorDoc): Boolean;
var
  S: TAiSession;
begin
  S := SessionOf(ADoc, False);
  Result := (S <> nil) and (S.Talk.Count > 0);
end;

{ ---- what is shown ---- }

procedure TAssistantPanel.Say(ASession: TAiSession; const AWords: String);
begin
  ASession.Talk.Add(spEditor, AWords);
  ASession.Stepping := False;
  if ASession = FNow then
    FView.Refresh;
end;

procedure TAssistantPanel.Step(ASession: TAiSession; const AWords: String);
begin
  if ASession.Stepping then
    ASession.Talk.Change(AWords)
  else
    ASession.Talk.Add(spEditor, AWords);
  ASession.Stepping := True;
  if ASession = FNow then
    FView.Refresh;
end;

procedure TAssistantPanel.DropStep(ASession: TAiSession);
begin
  if ASession.Stepping and (ASession.Talk.Count > 0) then
    ASession.Talk.Drop(ASession.Talk.Count - 1);
  ASession.Stepping := False;
end;

procedure TAssistantPanel.ShowAll;
var
  Working: Boolean;
begin
  Working := (FNow <> nil) and FNow.Running;
  FTitle.Caption := '';
  FCost.Caption := '';
  FWith.Caption := '';
  if FNow <> nil then
  begin
    FTitle.Caption := Format(STitle, [FNow.Name]);
    FCost.Caption := CostWords(FNow.Assistant.Cost);
    FWith.Caption := NamesOf(FNow.Attached);
    if FModel.Service = skOllama then
      FView.Welcome := SWelcomeHere
    else
      FView.Welcome := Format(SWelcome, [SERVICES[FModel.Service].Name, FNow.Name]);
  end;
  FSettings.Caption := FModel.Name;
  FWithRow.Visible := FWith.Caption <> '';
  FAsk.Visible := Working and (FNow.Question <> '');
  if FAsk.Visible then
    FQuestion.Caption := Format(SQuestion, [FNow.Question, SERVICES[FNow.Service].Name]);
  FNew.Enabled := (FNow <> nil) and not Working;
  FAttach.Enabled := FNew.Enabled;
  FSettings.Enabled := not Working;
  if Working then
    FSend.Caption := SStop
  else
    FSend.Caption := SSend;
  ShowChanges;
  BoxChange(nil);
  FView.Refresh;
end;

procedure TAssistantPanel.ShowChanges;
var
  C: TAiChange;
  Plus, Minus, At: Integer;
  S: String;
begin
  At := FList.ItemIndex;
  FShownChanges := nil;
  if FNow <> nil then
    FShownChanges := FNow.Assistant.Draft.Changes;
  FList.Items.BeginUpdate;
  try
    FList.Items.Clear;
    for C in FShownChanges do
    begin
      CountChanges(C.Old, C.New, Plus, Minus);
      S := Format('%s   +%d -%d', [C.Path, Plus, Minus]);
      if C.Moved then
        S := S + '   (!)';
      FList.Items.Add(S);
    end;
  finally
    FList.Items.EndUpdate;
  end;
  if (At < 0) or (At >= FList.Items.Count) then
    At := 0;
  if FList.Items.Count > 0 then
    FList.ItemIndex := At;
  FList.Visible := FShownChanges <> nil;
  if FShownChanges <> nil then
    FWaiting.Caption := Format(SWaiting, [Length(FShownChanges)])
  else
    FWaiting.Caption := SWaitingNone;
  FChanges.Visible := (FShownChanges <> nil) or ((FNow <> nil) and (FNow.Accepted <> nil));
  FSee.Parent.Visible := FShownChanges <> nil;
  ListClick(nil);
end;

procedure TAssistantPanel.ListClick(Sender: TObject);
var
  May: Boolean;
begin
  May := (FNow <> nil) and not FNow.Running;
  FSee.Enabled := FList.ItemIndex >= 0;
  FAccept.Enabled := May and FSee.Enabled;
  FDiscard.Enabled := FAccept.Enabled;
  FAcceptAll.Enabled := May and (FShownChanges <> nil);
  FDiscardAll.Enabled := FAcceptAll.Enabled;
  FUndo.Enabled := May and (FNow.Accepted <> nil);
end;

procedure TAssistantPanel.BoxChange(Sender: TObject);
begin
  FSend.Enabled := (FNow <> nil) and
    (FNow.Running or FNow.MayGoOn or (Trim(FBox.Text) <> ''));
end;

procedure TAssistantPanel.Enter_;
begin
  if FBox.CanFocus then
    FBox.SetFocus;
end;

function TAssistantPanel.InBox: Boolean;
begin
  Result := FBox.Focused;
end;

{ ---- a request ---- }

{ Can the host turn off the network of what it runs? It is asked once of each. }
function TAssistantPanel.Confines: Boolean;
var
  S: String;
begin
  S := '';
  if FHostAsked <> FWindow.Host() then
  begin
    FHostAsked := FWindow.Host();
    FConfines := (FHostAsked <> '') and RunAndCapture(FHostAsked, ['--help'], S) and
      (Pos('--no-network', S) > 0) and (Pos('--no-clipboard', S) > 0);
    FLooks := FConfines and (Pos('phosphor look ', S) > 0);
  end;
  Result := FConfines;
end;

{ The last request of a conversation that was read. }
procedure TAssistantPanel.FindAsked(ASession: TAiSession);
begin
  ASession.From := ASession.Talk.Count;
  ASession.Asked := '';
  while ASession.From > 0 do
  begin
    Dec(ASession.From);
    if ASession.Talk[ASession.From].Who = spPerson then
    begin
      ASession.Asked := ASession.Talk[ASession.From].Words;
      Exit;
    end;
  end;
  ASession.From := ASession.Talk.Count;
end;

procedure TAssistantPanel.Ask(ASession: TAiSession; const AWords: String;
  const AWith: TAttachments);
var
  W: TAiSettings;
  Defect, Words: String;
  Files: TAiSources;
begin
  if (ASession = nil) or ASession.Running then
    Exit;
  Defect := AttachDefect(AWith, FModel);
  if Defect <> '' then
  begin
    MessageDlg(Title, Defect, mtInformation, [mbOK], 0);
    Exit;
  end;
  Files := SourcesOf(ASession);
  if not IsUtf8(Files[0].Text) then
  begin
    MessageDlg(Title, Format(SNotUtf8, [ASession.Name]), mtInformation, [mbOK], 0);
    Exit;
  end;
  W := Default(TAiSettings);
  if SERVICES[FModel.Service].KeyStart <> '' then
    if not KeyFor(FModel.Service, W.Key) then
    begin
      MessageDlg(Title, Format(SNoKey, [SERVICES[FModel.Service].Name]), mtInformation,
        [mbOK], 0);
      SettingsClick(nil);
      if (SERVICES[FModel.Service].KeyStart <> '') and not KeyFor(FModel.Service, W.Key) then
        Exit;
    end;
  W.Model := FModel;
  W.Limit := FWindow.Settings.AssistantAttempts;
  W.Host := FWindow.Host();
  W.Confines := Confines;
  W.Looks := FLooks;
  W.Network := ASession.Network;
  W.Copies := Records + 'copies';
  W.Seconds := RunSeconds;
  Words := AdjustLineBreaks(Trim(AWords), tlbsLF);
  if ASession.Assistant.Continues(Words) then
  begin
    if ASession.From < 0 then
      FindAsked(ASession);
    if Words <> '' then
      ASession.Asked := Trim(ASession.Asked + #10#10 + Words);
    ASession.AskedWith := Concat(ASession.AskedWith, AWith);
  end
  else
  begin
    ASession.From := ASession.Talk.Count;
    ASession.Asked := Words;
    ASession.AskedWith := AWith;
  end;
  ASession.Stepping := False;
  ASession.Question := '';
  ASession.MayGoOn := False;
  if Words <> '' then
    ASession.Talk.Add(spPerson, Words, NamesOf(AWith));
  Step(ASession, SThinking);
  ASession.Service := FModel.Service;
  ASession.Running := True;
  try
    if Words <> '' then
      ASession.Assistant.Ask(Words, BlocksOf(AWith), Files, W)
    else
      ASession.Assistant.Ask('', nil, Files, W);
  finally
    Wipe(W.Key);
  end;
  FTimer.Enabled := True;
  if ASession = FNow then
    FView.GoToEnd;
  ShowAll;
end;

procedure TAssistantPanel.SendClick(Sender: TObject);
var
  Words: String;
  Taken: TAttachments;
  S: TAiSession;
begin
  S := FNow;
  if S = nil then
    Exit;
  if S.Running then
  begin
    S.Assistant.Stop;
    Exit;
  end;
  Words := Trim(FBox.Text);
  if (Words = '') and not S.MayGoOn then
    Exit;
  { What is attached needs a request to go with. }
  Taken := nil;
  if Words <> '' then
    Taken := S.Attached;
  Ask(S, Words, Taken);
  if not S.Running or (Words = '') then
    Exit;
  S.Attached := nil;
  FBox.Text := '';
  ShowAll;
end;

procedure TAssistantPanel.TimerTick(Sender: TObject);
var
  I: Integer;
  S: TAiSession;
  E: TAiEvent;
  Any: Boolean;
begin
  if FBusy then
    Exit;
  Any := False;
  E := Default(TAiEvent);
  for I := FSessions.Count - 1 downto 0 do
  begin
    S := TAiSession(FSessions[I]);
    if not S.Running then
      Continue;
    while S.Running and S.Assistant.Take(E) do
      Happened(S, E);
    Any := Any or S.Running;
  end;
  FTimer.Enabled := Any;
end;

procedure TAssistantPanel.Happened(ASession: TAiSession; const E: TAiEvent);
begin
  case E.Kind of
    aeStep: Step(ASession, E.Words);
    aeWords:
      begin
        DropStep(ASession);
        ASession.Talk.Add(spAssistant, E.Words);
        Step(ASession, SThinking);
      end;
    aeBad: Say(ASession, E.Words);
    aeUsage:
      if ASession = FNow then
        FCost.Caption := CostWords(ASession.Assistant.Cost);
    aeAsk:
      begin
        ASession.Question := E.Words;
        ShowAll;
      end;
    aeEnd: Ended(ASession, E);
  end;
end;

procedure TAssistantPanel.Ended(ASession: TAiSession; const E: TAiEvent);
begin
  { It has only to leave its last line. }
  ASession.Assistant.StopAndWait;
  ASession.Running := False;
  ASession.Question := '';
  if ASession.Stepping and (ASession.Talk.Count > 0) and
    (ASession.Talk[ASession.Talk.Count - 1].Words = SThinking) then
    ASession.Talk.Drop(ASession.Talk.Count - 1);
  ASession.Stepping := False;
  if E.Back then
  begin
    { It never was in the conversation: it goes back to where it can be written again. }
    ASession.Talk.Drop(ASession.From);
    ASession.Attached := Concat(ASession.AskedWith, ASession.Attached);
    if ASession.Asked <> '' then
    begin
      { Before what the person began to write since. }
      if ASession = FNow then
        ASession.Typed := FBox.Text;
      ASession.Typed := TrimRight(AdjustLineBreaks(ASession.Asked) + LineEnding + LineEnding +
        ASession.Typed);
      if ASession = FNow then
        FBox.Text := ASession.Typed;
    end;
    Say(ASession, E.Words);
  end
  else
  begin
    ASession.MayGoOn := E.Finish in [afStopped, afFailed];
    case E.Finish of
      afDone:
        if ASession.Assistant.Draft.Changes <> nil then
          Say(ASession, SReady);
      afErrors: Say(ASession, SErrors);
      afStopped: Say(ASession, SStopped);
      afFailed: Say(ASession, Format(SFailed, [E.Words]));
    end;
  end;
  if E.Back or (E.Finish = afDone) then
    ASession.AskedWith := nil;
  ASession.Assistant.Refresh(SourcesOf(ASession));
  { The first request came back: an earlier record would have it still. }
  if E.Back and not ASession.Assistant.Begun and (ASession.Path <> '') then
    ForgetTalk(Records, ASession.Path);
  Keep(ASession);
  ShowAll;
end;

procedure TAssistantPanel.YesClick(Sender: TObject);
var
  Path: String;
begin
  if (FNow = nil) or (FNow.Question = '') then
    Exit;
  Path := FNow.Question;
  FNow.Question := '';
  FNow.Assistant.Answer(Sender = FYes);
  if Sender = FYes then
    Say(FNow, Format(SAllowed, [Path]))
  else
    Say(FNow, Format(SDenied, [Path]));
  ShowAll;
end;

procedure TAssistantPanel.NoClick(Sender: TObject);
begin
  YesClick(Sender);
end;

procedure TAssistantPanel.BoxKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_RETURN) and (Shift = []) then
  begin
    Key := 0;
    { Enter does not stop: it is pressed without a thought. }
    if (FNow <> nil) and not FNow.Running then
      SendClick(Sender);
  end
  else if (Key = VK_V) and ((Shift = [ssCtrl]) or (Shift = [ssMeta])) then
    if PastePicture then
      Key := 0;
end;

function TAssistantPanel.PastePicture: Boolean;
var
  P: TPicture;
  Png: TPortableNetworkGraphic;
  S: TStringStream;
begin
  Result := (FNow <> nil) and Clipboard.HasPictureFormat and
    not Clipboard.HasFormat(CF_TEXT);
  if not Result then
    Exit;
  P := TPicture.Create;
  Png := TPortableNetworkGraphic.Create;
  S := TStringStream.Create('');
  try
    try
      P.Assign(Clipboard);
      Png.Assign(P.Graphic);
      Png.SaveToStream(S);
      Insert(AttachmentOf(Format('picture-%d.png', [Length(FNow.Attached) + 1]), S.DataString),
        FNow.Attached, Length(FNow.Attached));
    except
      on E: Exception do
        MessageDlg(Title, E.Message, mtWarning, [mbOK], 0);
    end;
  finally
    S.Free;
    Png.Free;
    P.Free;
  end;
  ShowAll;
end;

procedure TAssistantPanel.AttachClick(Sender: TObject);
var
  S: String;
begin
  if (FNow = nil) or not FOpen.Execute then
    Exit;
  for S in FOpen.Files do
    try
      Insert(ReadAttachment(S), FNow.Attached, Length(FNow.Attached));
    except
      on E: EAiAttach do
        MessageDlg(Title, E.Message, mtWarning, [mbOK], 0);
    end;
  ShowAll;
end;

procedure TAssistantPanel.ClearWithClick(Sender: TObject);
begin
  if FNow = nil then
    Exit;
  FNow.Attached := nil;
  ShowAll;
end;

procedure TAssistantPanel.SettingsClick(Sender: TObject);
var
  F: TFrmAiSettings;
  Network: Boolean;
begin
  F := TFrmAiSettings.Create(GetParentForm(Self));
  try
    Network := (FNow <> nil) and FNow.Network;
    if not F.Choose(FModel, FWindow.Settings.AssistantAttempts, Network) then
      Exit;
    if FNow <> nil then
      FNow.Network := Network;
    FWindow.Settings.AssistantModel := WordsOf(FModel);
    FWindow.Settings.Save;
  finally
    F.Free;
  end;
  ShowAll;
end;

procedure TAssistantPanel.NewClick(Sender: TObject);
var
  S: TAiSession;
  Lost: String;
begin
  S := SessionOf(FActive, False);
  if S = nil then
  begin
    { An included file, which gets one of its own. }
    S := SessionOf(FActive, True);
    if S <> nil then
      S.Chosen := True;
    ShowSession(S);
    Exit;
  end;
  if S.Running then
    Exit;
  Lost := '';
  if S.Assistant.Draft.Changes <> nil then
    Lost := SAndChanges;
  if (S.Talk.Count > 0) and (MessageDlg(Title, Format(SAskNew, [Lost]), mtConfirmation,
    [mbYes, mbNo], 0) <> mrYes) then
    Exit;
  if FNow = S then
    ShowSession(nil);
  if S.Path <> '' then
    ForgetTalk(Records, S.Path);
  FSessions.Remove(S);
  S.Free;
  S := SessionOf(FActive, True);
  S.Chosen := True;
  ShowSession(S);
  Enter_;
end;

{ ---- what the AI changed ---- }

procedure TAssistantPanel.SeeClick(Sender: TObject);
var
  F: TFrmAiDiff;
  C: TAiChange;
  Answer: Integer;
begin
  if FList.ItemIndex < 0 then
    Exit;
  if not FNow.Running then
  begin
    FNow.Assistant.Refresh(SourcesOf(FNow));
    ShowChanges;
    if FList.ItemIndex < 0 then
      Exit;
  end;
  C := FShownChanges[FList.ItemIndex];
  F := TFrmAiDiff.Create(GetParentForm(Self));
  try
    F.Fill(C, FWindow.Highlighter, FWindow.Settings.FontName, FWindow.Settings.FontSize,
      FWindow.Settings.DarkTheme, not FNow.Running);
    Answer := F.ShowModal;
  finally
    F.Free;
  end;
  if Answer = mrYes then
    Accept(C.Path)
  else if Answer = mrNo then
    Discard(C.Path);
end;

{ Puts a text in a file of the person, through its tab, and saves it. }
function TAssistantPanel.Place(ASession: TAiSession; const APath, AText: String): Boolean;
var
  D: TEditorDoc;
begin
  D := FWindow.DocOf(APath);
  if D = nil then
  begin
    FWindow.OpenFile(APath);
    D := FWindow.DocOf(APath);
  end;
  Result := D <> nil;
  if not Result then
  begin
    Say(ASession, Format(SNotSaved, [APath, SNoTab]));
    Exit;
  end;
  if D.ChangedOnDisk and (MessageDlg(Title, Format(SOnDisk, [APath]), mtConfirmation,
    [mbYes, mbNo], 0) <> mrYes) then
  begin
    Say(ASession, Format(SNotTaken, [APath]));
    Exit(False);
  end;
  D.ReplaceText(AText);
  { It is in the program now, saved or not, and Undo has to know it. }
  if not FWindow.SaveDoc(D) then
    Say(ASession, Format(SInTab, [APath]));
end;

procedure TAssistantPanel.Accept(const APath: String);
var
  S: TAiSession;
  D: TEditorDoc;
begin
  S := FNow;
  if (S = nil) or S.Running or FBusy then
    Exit;
  FBusy := True;
  try
    AcceptThem(S, APath);
    S.Assistant.Refresh(SourcesOf(S));
    Keep(S);
    { Back to the program, from the last file that opened. }
    D := FWindow.DocOf(S.Path);
    if (S.Path <> '') and (D <> nil) then
      FWindow.OpenFile(S.Path);
  finally
    FBusy := False;
  end;
  ShowAll;
end;

procedure TAssistantPanel.AcceptThem(ASession: TAiSession; const APath: String);
var
  All: TAiChanges;
  C: TAiChange;
  I: Integer;
  Taken: TAcceptedSet;
  Names, Ending, Path, Only: String;
  Shape: TTextShape;
  Good: Boolean;
begin
  Path := APath;
  Good := Path = ASession.Assistant.Draft.ProgramPath;
  { A program without a name gets one now: what it becomes has to be in a file. }
  if ASession.Path = '' then
  begin
    if not FWindow.SaveDoc(ASession.Doc) or (ASession.Path = '') then
      Exit;
    { And with it another path: what was asked for was not found by the old one, and
      nothing was accepted, in silence (2026-12-30). }
    if Good then
      Path := ASession.Assistant.Draft.ProgramPath;
  end;
  { The whole path stays when Refresh moves the root. }
  Only := '';
  for C in ASession.Assistant.Draft.Changes do
    if C.Path = Path then
      Only := C.FullPath;
  ASession.Assistant.Refresh(SourcesOf(ASession));
  Ending := LineEnding;
  if FWindow.DocOf(ASession.Path) <> nil then
    Ending := FWindow.DocOf(ASession.Path).Shape.Ending;
  Taken := nil;
  Names := '';
  All := ASession.Assistant.Draft.Changes;
  for I := 0 to High(All) do
  begin
    C := All[I];
    if (APath <> '') and (C.FullPath <> Only) then
      Continue;
    if C.Moved and (MessageDlg(Title, Format(SMoved, [C.Path]), mtConfirmation,
      [mbYes, mbNo], 0) <> mrYes) then
      Continue;
    Good := False;
    if C.Created and not FileExistsUTF8(C.FullPath) then
      try
        if not ForceDirectoriesUTF8(ExtractFilePath(C.FullPath)) then
          raise EInOutError.Create(SNoFolder);
        Shape := DetectShape(C.New);
        if Shape.Ending = #10 then
          WriteWholeFile(C.FullPath, StringReplace(C.New, #10, Ending, [rfReplaceAll]))
        else
          WriteWholeFile(C.FullPath, C.New);
        FWindow.OpenFile(C.FullPath);
        Good := True;
      except
        on E: Exception do
          Say(ASession, Format(SNotSaved, [C.Path, E.Message]));
      end
    else if not C.Created or (MessageDlg(Title, Format(SExists, [C.Path]), mtConfirmation,
      [mbYes, mbNo], 0) = mrYes) then
    begin
      if C.Created then
      begin
        { It is not ours to remove in an Undo. }
        C.Created := False;
        if not ReadText(C.FullPath, C.Old) then
          Continue;
        C.Old := AdjustLineBreaks(C.Old, tlbsLF);
      end;
      Good := Place(ASession, C.FullPath, C.New);
    end;
    if not Good then
      Continue;
    ASession.Assistant.Draft.Accepted(C.FullPath);
    ASession.Assistant.Note('the person accepted your changes in ' + C.Path);
    Insert(C, Taken, Length(Taken));
    if Names <> '' then
      Names := Names + ', ';
    Names := Names + C.Path;
  end;
  if Taken = nil then
    Exit;
  Insert(Taken, ASession.Accepted, Length(ASession.Accepted));
  Say(ASession, Format(SAccepted, [Names]));
end;

procedure TAssistantPanel.UndoClick(Sender: TObject);
var
  S: TAiSession;
  Last, Rest: TAcceptedSet;
  C: TAiChange;
  I: Integer;
  Current, Back, Names: String;
  Good, Said: Boolean;
begin
  S := FNow;
  if (S = nil) or S.Running or FBusy or (S.Accepted = nil) then
    Exit;
  Last := S.Accepted[High(S.Accepted)];
  SetLength(S.Accepted, High(S.Accepted));
  Rest := nil;
  Names := '';
  FBusy := True;
  try
    { What the person wrote since is in the draft too, or accepting again would lose it. }
    S.Assistant.Refresh(SourcesOf(S));
    for I := High(Last) downto 0 do
    begin
      C := Last[I];
      if not ReadText(C.FullPath, Current) then
        Continue;
      Current := AdjustLineBreaks(Current, tlbsLF);
      Good := False;
      { It says why itself, when it does not. }
      Said := False;
      if C.Created then
      begin
        { Nothing of the person goes with it. }
        if (FWindow.DocOf(C.FullPath) <> nil) and FWindow.DocOf(C.FullPath).ChangedOnDisk then
        begin
          Say(S, Format(SOthers, [C.Path]));
          Said := True;
        end
        else if TrimRight(Current) = TrimRight(C.New) then
        begin
          Good := DeleteFileUTF8(C.FullPath);
          if Good and (FWindow.DocOf(C.FullPath) <> nil) then
            FWindow.CloseDoc(FWindow.DocOf(C.FullPath));
        end;
      end
      else if MergeTexts(C.New, C.Old, Current, Back) then
      begin
        Good := Place(S, C.FullPath, Back);
        Said := True;
      end;
      if not Good then
      begin
        if not Said then
          Say(S, Format(SNotUndone, [C.Path]));
        Insert(C, Rest, 0);
        Continue;
      end;
      if C.Created then
        S.Assistant.Draft.Undone(C.FullPath, '', True)
      else
        S.Assistant.Draft.Undone(C.FullPath, Back, False);
      S.Assistant.Note('the person took back your changes in ' + C.Path +
        ' after accepting them, and they wait again');
      if Names <> '' then
        Names := Names + ', ';
      Names := Names + C.Path;
    end;
    if Rest <> nil then
      Insert(Rest, S.Accepted, Length(S.Accepted));
    if Names <> '' then
      Say(S, Format(SUndone, [Names]));
    S.Assistant.Refresh(SourcesOf(S));
    Keep(S);
    if FWindow.DocOf(S.Path) <> nil then
      FWindow.OpenFile(S.Path);
  finally
    FBusy := False;
  end;
  ShowAll;
end;

procedure TAssistantPanel.Discard(const APath: String);
var
  C: TAiChange;
  Names: String;
begin
  if (FNow = nil) or FNow.Running then
    Exit;
  Names := '';
  for C in FNow.Assistant.Draft.Changes do
  begin
    if (APath <> '') and (C.Path <> APath) then
      Continue;
    if Names <> '' then
      Names := Names + ', ';
    Names := Names + C.Path;
  end;
  if (Names = '') or (MessageDlg(Title, Format(SAskDiscard, [Names]), mtConfirmation,
    [mbYes, mbNo], 0) <> mrYes) then
    Exit;
  for C in FNow.Assistant.Draft.Changes do
    if (APath = '') or (C.Path = APath) then
    begin
      FNow.Assistant.Draft.Discard(C.Path);
      FNow.Assistant.Note('the person discarded your changes in ' + C.Path);
    end;
  Say(FNow, Format(SDiscarded, [Names]));
  Keep(FNow);
  ShowAll;
end;

procedure TAssistantPanel.AcceptClick(Sender: TObject);
begin
  if FList.ItemIndex >= 0 then
    Accept(FShownChanges[FList.ItemIndex].Path);
end;

procedure TAssistantPanel.DiscardClick(Sender: TObject);
begin
  if FList.ItemIndex >= 0 then
    Discard(FShownChanges[FList.ItemIndex].Path);
end;

procedure TAssistantPanel.AcceptAllClick(Sender: TObject);
begin
  Accept('');
end;

procedure TAssistantPanel.DiscardAllClick(Sender: TObject);
begin
  Discard('');
end;

{ ---- from the editor ---- }

{ The lines of the selection, whole, or the one of the caret. }
function Chosen(ADoc: TEditorDoc): String;
var
  First, Last, I: Integer;
begin
  First := ADoc.CaretLine;
  Last := First;
  if ADoc.Edit.SelAvail then
  begin
    First := ADoc.Edit.BlockBegin.Y;
    Last := ADoc.Edit.BlockEnd.Y;
    if (Last > First) and (ADoc.Edit.BlockEnd.X = 1) then
      Dec(Last);
  end;
  Result := Format(SLines, [ExtractFileName(ADoc.FullDisplayName), First, Last]) + #10'```';
  for I := First to Last do
    if I <= ADoc.Edit.Lines.Count then
      Result := Result + #10 + ADoc.Edit.Lines[I - 1];
  Result := Result + #10'```';
end;

procedure TAssistantPanel.ExplainSelection;
begin
  if (FNow = nil) or (FActive = nil) then
    Exit;
  if FNow.Running then
    MessageDlg(Title, SFinishFirst, mtInformation, [mbOK], 0)
  else
    Ask(FNow, SExplain + #10#10 + Chosen(FActive), nil);
end;

procedure TAssistantPanel.ChangeSelection;
var
  Words: String;
begin
  if (FNow = nil) or (FActive = nil) then
    Exit;
  Words := FBox.Text;
  if Trim(Words) <> '' then
    Words := TrimRight(Words) + LineEnding + LineEnding;
  FBox.Text := Words + AdjustLineBreaks(Chosen(FActive)) + LineEnding + LineEnding + SChange;
  FBox.SelStart := UTF8Length(FBox.Text);
  Enter_;
end;

procedure TAssistantPanel.Fix(const AWords: String);
begin
  if FNow = nil then
    Exit;
  if FNow.Running then
    MessageDlg(Title, SFinishFirst, mtInformation, [mbOK], 0)
  else
    Ask(FNow, SFix + #10 + AWords, nil);
end;

function TAssistantPanel.Report: String;
var
  F: TFrmAiSettings;
  D: TFrmAiDiff;
  C: TAiChange;
begin
  C := Default(TAiChange);
  C.Path := 'x.bas';
  C.Old := 'a'#10'b'#10;
  C.New := 'a'#10'c'#10;
  F := TFrmAiSettings.Create(nil);
  D := TFrmAiDiff.Create(nil);
  try
    D.Fill(C, FWindow.Highlighter, FWindow.Settings.FontName, FWindow.Settings.FontSize,
      False, True);
    Result := Format('model %s, box "%s", settings %d components, differences %d lines',
      [FSettings.Caption, FBox.TextHint, F.ComponentCount, D.LineCount]);
  finally
    F.Free;
    D.Free;
  end;
end;

end.
