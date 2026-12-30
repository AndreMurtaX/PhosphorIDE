unit uaiforms;

{ THE TWO WINDOWS OF THE ASSISTANT: what it works with, and the differences of a file. Built
  in code, so that there is no .lfm to name a property that is not there. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, StdCtrls, ExtCtrls, Spin, Dialogs,
  SynEdit, SynEditHighlighter, SynEditMiscClasses, SynEditTypes, SynGutterLineNumber,
  uaiservices, uaiclient, uaikeys, uaidraft, uaidiff;

type
  TModelLoader = class;

  { Which model, whose key, how many attempts. }
  TFrmAiSettings = class(TForm)
  private
    FService: TComboBox;
    FFilter: TEdit;
    FList: TListBox;
    FSaid, FKeySaid: TLabel;
    FKey: TEdit;
    FForget: TButton;
    FKeyRow: TPanel;
    FAttempts: TSpinEdit;
    FNetwork: TCheckBox;
    FTimer: TTimer;
    FLoader: TModelLoader;
    FAll, FShown: TModels;
    FModel: TModelInfo;
    procedure ServiceChange(Sender: TObject);
    procedure FilterChange(Sender: TObject);
    procedure ListClick(Sender: TObject);
    procedure TimerTick(Sender: TObject);
    procedure ForgetClick(Sender: TObject);
    procedure CanClose_(Sender: TObject; var ACanClose: Boolean);
    procedure EndLoader;
    procedure Fill;
    procedure ShowKey;
    function Kind: TServiceKind;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    { False: nothing changes. }
    function Choose(var AModel: TModelInfo; var AAttempts: Integer;
      var ANetwork: Boolean): Boolean;
  end;

  { mrYes to accept, mrNo to discard. }
  TFrmAiDiff = class(TForm)
  private
    FEdit: TSynEdit;
    FSaid: TLabel;
    FAccept, FDiscard: TButton;
    FLines: TDiffLines;
    FDark: Boolean;
    procedure Paint_(Sender: TObject; ALine: Integer; var ASpecial: Boolean;
      AMarkup: TSynSelectedColor);
    procedure Number(Sender: TSynGutterLineNumber; ALine: Integer; out AText: String;
      const ALineInfo: TSynEditGutterLineInfo);
  public
    constructor Create(AOwner: TComponent); override;
    procedure Fill(const AChange: TAiChange; AHighlighter: TSynCustomHighlighter;
      const AFont: String; ASize: Integer; ADark, AMayAct: Boolean);
    function LineCount: Integer;
  end;

  { The models of a service that has to be asked. It is polled, as all threads here. }
  TModelLoader = class(TThread)
  private
    FClient: TAiClient;
    FKind: TServiceKind;
  public
    Models: TModels;
    Words: String;
    constructor Create(AKind: TServiceKind);
    destructor Destroy; override;
    procedure Execute; override;
    procedure Give_Up;
  end;

{ The key of a service: of this run, or of the keyring. False: there is none. }
function KeyFor(AKind: TServiceKind; out AKey: String): Boolean;
{ 'US$ 0.0123', or '' when nothing is known. }
function CostWords(ACost: Double): String;

implementation

uses
  LazUTF8, fpjson;

resourcestring
  SSettings = 'Assistant Settings';
  SService = 'Service';
  SFilter = 'Find a model by a part of its name';
  SModel = 'Model';
  SAttempts = 'Attempts at correcting the program in one request';
  SNetwork = 'In this conversation, the programs it runs may use the network';
  SOk = 'OK';
  SCancel = 'Cancel';
  SClose = 'Close';
  SForget = 'Forget';
  SAskKey = 'The key of %s. It is made at %s.';
  SHasKey = 'There is a key of %s in the keyring of this computer. Write here only to change it.';
  SHasKept = 'There is a key of %s until this program closes. Write here only to change it.';
  SFreeTier = 'Without billing, Google uses what you send to improve its products, and people may read it.';
  SNoKey = '%s runs in this computer and takes no key.';
  SAsking = 'Asking %s...';
  SPrices = '%d models. The prices are in US$ for a million tokens, in and out.';
  SNoneHere = 'Ollama has no model that runs in this computer and can call tools.';
  SNotKey = 'This does not look like a key of %s, which begins with %s.';
  SOtherKey = 'This is a key of %s, and not of %s.';
  SNoRing = 'The key could not be kept in the keyring of this computer:'#10'%s'#10#10 +
    'Use it only until this program closes?';
  SPick = 'Choose a model.';
  SForgetAsk = 'Take the key of %s out of the keyring of this computer?';
  SAccept = 'Accept';
  SDiscard = 'Discard';
  SNewFile = '%s: a new file, %d lines';
  SChanged = '%s: %d lines come (+), %d go (-)';
  SMovedToo = '. You changed the same part after the assistant did';

var
  { Where there is no keyring, a key stays only here. }
  Kept: array[TServiceKind] of String;

function KeyFor(AKind: TServiceKind; out AKey: String): Boolean;
begin
  AKey := Kept[AKind];
  Result := AKey <> '';
  if Result then
    Exit;
  try
    Result := ReadSecret(KeyName(SERVICES[AKind].Name), AKey) and (AKey <> '');
  except
    on E: ECredential do
      Result := False;
  end;
end;

function CostWords(ACost: Double): String;
begin
  Result := '';
  if ACost > 0 then
    if ACost < 0.01 then
      Result := 'US$ ' + FormatFloat('0.0000', ACost)
    else
      Result := 'US$ ' + FormatFloat('0.00', ACost);
end;

{ ---- the loader ---- }

constructor TModelLoader.Create(AKind: TServiceKind);
begin
  FKind := AKind;
  FClient := TAiClient.Create('', AKind);
  inherited Create(False);
end;

destructor TModelLoader.Destroy;
begin
  inherited Destroy;
  FClient.Free;
end;

procedure TModelLoader.Give_Up;
begin
  FClient.Stop;
end;

procedure TModelLoader.Execute;
var
  Text, Why, Name: String;
  M: TModelInfo;
  Asked: TJSONObject;
begin
  try
    if FKind = skOpenRouter then
    begin
      if FClient.Fetch('GET', '/api/v1/models', '', Text, Why) then
        Models := OpenRouterModels(Text)
      else
        Words := Why;
      Exit;
    end;
    if not FClient.Fetch('GET', '/api/tags', '', Text, Why) then
    begin
      Words := Why;
      Exit;
    end;
    for Name in OllamaNames(Text) do
    begin
      Asked := TJSONObject.Create(['model', Name]);
      try
        if FClient.Fetch('POST', '/api/show', Asked.AsJSON, Text, Why) and
          OllamaModel(Name, Text, M) then
          Insert(M, Models, Length(Models));
      finally
        Asked.Free;
      end;
      if FClient.Stopped then
        Exit;
    end;
    if Models = nil then
      Words := SNoneHere;
  except
    on E: Exception do
      Words := E.Message;
  end;
end;

{ ---- the settings ---- }

{ The controls one under the other, or one over the other from the bottom, or from the
  right to the left. Said, and not left to Align, which orders by where each one was. }
procedure Pile(ASide: TAnchorKind; const AControls: array of TControl);
const
  Opposite: array[TAnchorKind] of TAnchorKind = (akBottom, akRight, akLeft, akTop);
var
  I: Integer;
  K: TAnchorKind;
begin
  for I := 0 to High(AControls) do
  begin
    AControls[I].Align := alNone;
    AControls[I].Anchors := [Low(TAnchorKind)..High(TAnchorKind)] - [Opposite[ASide]];
    for K := Low(TAnchorKind) to High(TAnchorKind) do
      if (K = ASide) and (I > 0) then
        AControls[I].AnchorToNeighbour(K, 0, AControls[I - 1])
      else if K <> Opposite[ASide] then
        AControls[I].AnchorParallel(K, 0, AControls[I].Parent);
  end;
end;

constructor TFrmAiSettings.Create(AOwner: TComponent);
var
  Row, Buttons: TPanel;
  Service, Model, Tries: TLabel;
  Yes, No: TButton;
  K: TServiceKind;
  Gap: Integer;

  function Words(const AText: String; AParent: TWinControl): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Caption := AText;
    Result.WordWrap := True;
    Result.BorderSpacing.Around := Gap;
    Result.Parent := AParent;
  end;

  procedure Put(AControl: TWinControl; AParent: TWinControl);
  begin
    AControl.BorderSpacing.Around := Gap;
    AControl.Parent := AParent;
  end;

  function NewButton(const ACaption: String; AResult: TModalResult): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Caption := ACaption;
    Result.ModalResult := AResult;
    Result.AutoSize := True;
    Result.Constraints.MinWidth := Scale96ToFont(80);
    Result.BorderSpacing.Around := Gap;
    Result.Parent := Row;
  end;

begin
  inherited CreateNew(AOwner);
  Caption := SSettings;
  Position := poOwnerFormCenter;
  BorderIcons := [biSystemMenu];
  Gap := Scale96ToFont(6);
  Width := Scale96ToFont(480);
  Height := Scale96ToFont(560);
  OnCloseQuery := @CanClose_;

  Row := TPanel.Create(Self);
  Row.BevelOuter := bvNone;
  Row.AutoSize := True;
  Row.Parent := Self;
  No := NewButton(SCancel, mrCancel);
  No.Cancel := True;
  Yes := NewButton(SOk, mrOk);
  Yes.Default := True;
  Pile(akRight, [Yes, No]);
  Buttons := Row;

  Service := Words(SService, Self);
  FService := TComboBox.Create(Self);
  FService.Style := csDropDownList;
  for K in TServiceKind do
    FService.Items.Add(SERVICES[K].Name);
  FService.OnChange := @ServiceChange;
  Put(FService, Self);
  FKeyRow := TPanel.Create(Self);
  FKeyRow.BevelOuter := bvNone;
  FKeyRow.AutoSize := True;
  FKeyRow.Parent := Self;
  FKeySaid := Words('', FKeyRow);
  FForget := TButton.Create(Self);
  FForget.Caption := SForget;
  FForget.AutoSize := True;
  FForget.OnClick := @ForgetClick;
  FKey := TEdit.Create(Self);
  FKey.PasswordChar := '*';
  FKey.EchoMode := emPassword;
  Put(FKey, FKeyRow);
  Put(FForget, FKeyRow);
  Pile(akTop, [FKeySaid, FKey, FForget]);

  Model := Words(SModel, Self);
  FFilter := TEdit.Create(Self);
  FFilter.TextHint := SFilter;
  FFilter.OnChange := @FilterChange;
  Put(FFilter, Self);

  FNetwork := TCheckBox.Create(Self);
  FNetwork.Caption := SNetwork;
  FNetwork.BorderSpacing.Around := Gap;
  FNetwork.Parent := Self;
  Row := TPanel.Create(Self);
  Row.BevelOuter := bvNone;
  Row.AutoSize := True;
  Row.Parent := Self;
  FAttempts := TSpinEdit.Create(Self);
  FAttempts.MinValue := 1;
  FAttempts.MaxValue := 20;
  FAttempts.Width := Scale96ToFont(70);
  FAttempts.BorderSpacing.Around := Gap;
  FAttempts.Parent := Row;
  Tries := Words(SAttempts, Row);
  Tries.WordWrap := False;
  FAttempts.Anchors := [akTop, akRight];
  FAttempts.AnchorParallel(akTop, 0, Row);
  FAttempts.AnchorParallel(akRight, 0, Row);
  Tries.AnchorParallel(akLeft, 0, Row);
  Tries.AnchorVerticalCenterTo(FAttempts);
  FSaid := Words('', Self);

  FList := TListBox.Create(Self);
  FList.BorderSpacing.Around := Gap;
  FList.OnClick := @ListClick;
  FList.Parent := Self;
  Pile(akBottom, [Buttons, Row, FNetwork, FSaid, FList]);
  Pile(akTop, [Service, FService, FKeyRow, Model, FFilter]);
  FList.AnchorToNeighbour(akTop, 0, FFilter);
  FList.Anchors := [akLeft, akTop, akRight, akBottom];

  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 100;
  FTimer.OnTimer := @TimerTick;
end;

destructor TFrmAiSettings.Destroy;
begin
  EndLoader;
  inherited Destroy;
end;

procedure TFrmAiSettings.EndLoader;
begin
  FTimer.Enabled := False;
  if FLoader = nil then
    Exit;
  FLoader.Give_Up;
  { It may be looking for a name in the network, which nothing stops: it ends alone. }
  if FLoader.Finished then
    FLoader.Free
  else
    FLoader.FreeOnTerminate := True;
  FLoader := nil;
end;

function TFrmAiSettings.Kind: TServiceKind;
begin
  Result := TServiceKind(FService.ItemIndex);
end;

procedure TFrmAiSettings.ShowKey;
var
  Key: String;
  Has: Boolean;
begin
  FKey.Text := '';
  Has := KeyFor(Kind, Key);
  Wipe(Key);
  if SERVICES[Kind].KeyStart = '' then
    FKeySaid.Caption := Format(SNoKey, [SERVICES[Kind].Name])
  else if Has and (Kept[Kind] <> '') then
    FKeySaid.Caption := Format(SHasKept, [SERVICES[Kind].Name])
  else if Has then
    FKeySaid.Caption := Format(SHasKey, [SERVICES[Kind].Name])
  else
    FKeySaid.Caption := Format(SAskKey, [SERVICES[Kind].Name, SiteOf(Kind)]);
  if Kind = skGoogle then
    FKeySaid.Caption := FKeySaid.Caption + ' ' + SFreeTier;
  FKey.Visible := SERVICES[Kind].KeyStart <> '';
  FForget.Visible := Has and FKey.Visible;
end;

procedure TFrmAiSettings.ServiceChange(Sender: TObject);
var
  I: Integer;
begin
  EndLoader;
  FAll := nil;
  FFilter.OnChange := nil;
  FFilter.Text := '';
  FFilter.OnChange := @FilterChange;
  ShowKey;
  case Kind of
    skAnthropic:
      for I := 0 to High(MODELS) do
        Insert(ClaudeModel(I), FAll, I);
    skOpenAI, skGoogle: FAll := ListedModels(Kind);
    skDeepSeek: FAll := DeepSeekModels;
  else
    FLoader := TModelLoader.Create(Kind);
    FTimer.Enabled := True;
  end;
  Fill;
  if FLoader <> nil then
    FSaid.Caption := Format(SAsking, [SERVICES[Kind].Name]);
end;

procedure TFrmAiSettings.TimerTick(Sender: TObject);
var
  Why: String;
begin
  if (FLoader = nil) or not FLoader.Finished then
    Exit;
  FAll := FLoader.Models;
  Why := FLoader.Words;
  EndLoader;
  Fill;
  if Why <> '' then
    FSaid.Caption := Why;
end;

procedure TFrmAiSettings.Fill;
var
  M: TModelInfo;
  Find, S: String;
begin
  Find := UTF8LowerCase(Trim(FFilter.Text));
  FShown := nil;
  FList.Items.BeginUpdate;
  try
    FList.Items.Clear;
    for M in FAll do
      if (Find = '') or (Pos(Find, UTF8LowerCase(M.Name + ' ' + M.Id)) > 0) then
      begin
        S := M.Name;
        if (M.Input >= 0) and (M.Service <> skOllama) then
          S := S + Format('   %s / %s', [FormatFloat('0.##', M.Input), FormatFloat('0.##', M.Output)]);
        FList.Items.Add(S);
        Insert(M, FShown, Length(FShown));
        if (M.Service = FModel.Service) and (M.Id = FModel.Id) then
          FList.ItemIndex := High(FShown);
      end;
  finally
    FList.Items.EndUpdate;
  end;
  if (FList.ItemIndex < 0) and (FShown <> nil) and (Find = '') then
    FList.ItemIndex := 0;
  FSaid.Caption := '';
  if (FAll <> nil) and (Kind <> skOllama) then
    FSaid.Caption := Format(SPrices, [Length(FAll)]);
end;

procedure TFrmAiSettings.FilterChange(Sender: TObject);
begin
  if FLoader = nil then
    Fill;
end;

procedure TFrmAiSettings.ListClick(Sender: TObject);
begin
  if FList.ItemIndex >= 0 then
    FModel := FShown[FList.ItemIndex];
end;

procedure TFrmAiSettings.ForgetClick(Sender: TObject);
begin
  if MessageDlg(SSettings, Format(SForgetAsk, [SERVICES[Kind].Name]), mtConfirmation,
    [mbYes, mbNo], 0) <> mrYes then
    Exit;
  Wipe(Kept[Kind]);
  try
    DeleteSecret(KeyName(SERVICES[Kind].Name));
  except
    on E: ECredential do
      MessageDlg(SSettings, E.Message, mtError, [mbOK], 0);
  end;
  ShowKey;
end;

procedure TFrmAiSettings.CanClose_(Sender: TObject; var ACanClose: Boolean);
var
  Key: String;
  Other: TServiceKind;

  procedure Refuse(const AWords: String; AControl: TWinControl);
  begin
    ACanClose := False;
    ModalResult := mrNone;
    MessageDlg(SSettings, AWords, mtWarning, [mbOK], 0);
    if AControl.CanFocus then
      AControl.SetFocus;
  end;

begin
  if ModalResult <> mrOk then
    Exit;
  Key := Trim(FKey.Text);
  if FKey.Visible and (Key <> '') then
  begin
    if KeyOfAnother(Key, Kind, Other) then
    begin
      Refuse(Format(SOtherKey, [SERVICES[Other].Name, SERVICES[Kind].Name]), FKey);
      Exit;
    end;
    if not LooksLikeKey(Key, Kind) then
    begin
      Refuse(Format(SNotKey, [SERVICES[Kind].Name, SERVICES[Kind].KeyStart]), FKey);
      Exit;
    end;
  end;
  if FList.ItemIndex < 0 then
  begin
    Refuse(SPick, FFilter);
    Exit;
  end;
  if FKey.Visible and (Key <> '') then
  begin
    try
      WriteSecret(KeyName(SERVICES[Kind].Name), Key);
      Wipe(Kept[Kind]);
    except
      on E: ECredential do
        if MessageDlg(SSettings, Format(SNoRing, [E.Message]), mtConfirmation,
          [mbYes, mbNo], 0) = mrYes then
          Kept[Kind] := Key
        else
        begin
          ACanClose := False;
          ModalResult := mrNone;
          Exit;
        end;
    end;
    FKey.Text := '';
  end;
  FModel := FShown[FList.ItemIndex];
end;

function TFrmAiSettings.Choose(var AModel: TModelInfo; var AAttempts: Integer;
  var ANetwork: Boolean): Boolean;
begin
  FModel := AModel;
  FAttempts.Value := AAttempts;
  FNetwork.Checked := ANetwork;
  FService.ItemIndex := Ord(AModel.Service);
  ServiceChange(nil);
  Result := ShowModal = mrOk;
  FKey.Text := '';
  if not Result then
    Exit;
  AModel := FModel;
  AAttempts := FAttempts.Value;
  ANetwork := FNetwork.Checked;
end;

{ ---- the differences ---- }

constructor TFrmAiDiff.Create(AOwner: TComponent);
var
  Row: TPanel;
  No: TButton;
  Gap: Integer;

  function NewButton(const ACaption: String; AResult: TModalResult): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Caption := ACaption;
    Result.ModalResult := AResult;
    Result.AutoSize := True;
    Result.Constraints.MinWidth := Scale96ToFont(80);
    Result.BorderSpacing.Around := Gap;
    Result.Parent := Row;
  end;

begin
  inherited CreateNew(AOwner);
  Position := poOwnerFormCenter;
  Width := Scale96ToFont(860);
  Height := Scale96ToFont(560);
  Gap := Scale96ToFont(6);
  Row := TPanel.Create(Self);
  Row.BevelOuter := bvNone;
  Row.AutoSize := True;
  Row.Align := alBottom;
  Row.Parent := Self;
  No := NewButton(SClose, mrCancel);
  No.Cancel := True;
  FDiscard := NewButton(SDiscard, mrNo);
  FAccept := NewButton(SAccept, mrYes);
  Pile(akRight, [FAccept, FDiscard, No]);
  FSaid := TLabel.Create(Self);
  FSaid.Align := alTop;
  FSaid.WordWrap := True;
  FSaid.BorderSpacing.Around := Gap;
  FSaid.Parent := Self;
  FEdit := TSynEdit.Create(Self);
  FEdit.Align := alClient;
  FEdit.ReadOnly := True;
  FEdit.RightEdge := 0;
  FEdit.OnSpecialLineMarkup := @Paint_;
  FEdit.Gutter.LineNumberPart(0).OnFormatLineNumber := @Number;
  FEdit.Gutter.LineNumberPart(0).DigitCount := 7;
  FEdit.Gutter.LineNumberPart(0).AutoSize := True;
  FEdit.Gutter.CodeFoldPart(0).Visible := False;
  FEdit.Parent := Self;
end;

procedure TFrmAiDiff.Fill(const AChange: TAiChange; AHighlighter: TSynCustomHighlighter;
  const AFont: String; ASize: Integer; ADark, AMayAct: Boolean);
var
  L: TDiffLine;
  Plus, Minus: Integer;
  All: TStringList;
begin
  Caption := AChange.Path;
  FDark := ADark;
  FAccept.Enabled := AMayAct;
  FDiscard.Enabled := AMayAct;
  FLines := DiffLines(AChange.Old, AChange.New);
  CountChanges(AChange.Old, AChange.New, Plus, Minus);
  if AChange.Created then
    FSaid.Caption := Format(SNewFile, [AChange.Path, Plus])
  else
    FSaid.Caption := Format(SChanged, [AChange.Path, Plus, Minus]);
  if AChange.Moved then
    FSaid.Caption := FSaid.Caption + SMovedToo;
  FEdit.Font.Name := AFont;
  FEdit.Font.Size := ASize;
  FEdit.Color := clWhite;
  FEdit.Font.Color := clBlack;
  if ADark then
  begin
    FEdit.Color := clBlack;
    FEdit.Font.Color := clWhite;
  end;
  if SameText(ExtractFileExt(AChange.Path), '.bas') then
    FEdit.Highlighter := AHighlighter;
  All := TStringList.Create;
  try
    for L in FLines do
      All.Add(L.Text);
    FEdit.Lines.Assign(All);
  finally
    All.Free;
  end;
end;

function TFrmAiDiff.LineCount: Integer;
begin
  Result := Length(FLines);
end;

procedure TFrmAiDiff.Paint_(Sender: TObject; ALine: Integer; var ASpecial: Boolean;
  AMarkup: TSynSelectedColor);
const
  { As $BBGGRR. }
  Backs: array[Boolean, dkRemoved..dkGap] of TColor = (
    ($DCDCFF, $DCFFDC, $E8E8E8), ($202058, $1E4A1E, $303030));
begin
  ASpecial := (ALine > 0) and (ALine <= Length(FLines)) and
    (FLines[ALine - 1].Kind <> dkSame);
  { Without this the letters are of a selection: white. }
  AMarkup.Foreground := clNone;
  if ASpecial then
    AMarkup.Background := Backs[FDark, FLines[ALine - 1].Kind];
end;

{ The number of the line and what became of it, for who does not tell the colours. }
procedure TFrmAiDiff.Number(Sender: TSynGutterLineNumber; ALine: Integer; out AText: String;
  const ALineInfo: TSynEditGutterLineInfo);
begin
  AText := '';
  if (ALine < 1) or (ALine > Length(FLines)) then
    Exit;
  with FLines[ALine - 1] do
    case Kind of
      dkSame: AText := IntToStr(NewNo) + '  ';
      dkRemoved: AText := IntToStr(OldNo) + ' -';
      dkAdded: AText := IntToStr(NewNo) + ' +';
      dkGap: AText := '...';
    end;
end;

procedure WipeAll;
var
  K: TServiceKind;
begin
  for K in TServiceKind do
    Wipe(Kept[K]);
end;

finalization
  WipeAll;
end.
