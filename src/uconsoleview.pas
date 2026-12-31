unit uconsoleview;

{ Shows the console of a program that draws: uphosphorconsole has what is on it.

  A SYNEDIT THAT NOBODY WRITES IN. It has the scroll bars, the selection, the copy and the
  even columns already, and its colours come from a highlighter -- which here asks the
  console for the pens of a line instead of reading words.

  IT TAKES THE PLACE OF THE PLAIN PANE only when a program draws. A memo is read by a screen
  reader and by tools/lane, and this is not, so output that is only text stays there.

  THE LINES ARE NOT PASSED ON ONE BY ONE. A program that draws prints hundreds of pieces in
  a moment; Later asks for one update, which the message loop makes once for all of them.

  MIT License. Copyright (c) 2026 Andre Murta. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Controls, Forms, Graphics, Menus, SynEdit, SynEditTypes,
  SynEditHighlighter, uphosphorconsole;

type
  { TConsolePens }

  TConsolePens = class(TSynCustomHighlighter)
  private
    FConsole: TPhosphorConsole;
    FRuns: TConsoleRuns;
    { SynEdit of Lazarus 3.6 does not give back the line that it was handed. }
    FText: String;
    FRun, FLength: Integer;
    { One for each pen that was seen: SynEdit keeps the one that it was given. }
    FKnown: TFPList;
    FPlain: TSynHighlighterAttributes;
    procedure Forget;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    class function GetLanguageName: String; override;
    procedure SetLine(const NewValue: String; LineNumber: Integer); override;
    procedure Next; override;
    function GetEol: Boolean; override;
    function GetToken: String; override;
    procedure GetTokenEx(out TokenStart: PChar; out TokenLength: Integer); override;
    function GetTokenPos: Integer; override;
    function GetTokenKind: Integer; override;
    function GetTokenAttribute: TSynHighlighterAttributes; override;
    function GetDefaultAttribute(Index: Integer): TSynHighlighterAttributes; override;
  end;

  { TConsoleView }

  TConsoleView = class(TSynEdit)
  private
    FConsole: TPhosphorConsole;
    FPens: TConsolePens;
    FAsked: Boolean;
    procedure CopyClick(Sender: TObject);
    procedure AllClick(Sender: TObject);
    procedure UpdateNow(Data: PtrInt);
  public
    { AMenus owns the menu of the right button, so that it is dark with the others. }
    constructor CreateFor(AMenus: TComponent; AConsole: TPhosphorConsole);
    destructor Destroy; override;
    procedure Later;
    procedure ShowConsole;
    { The font of the text, and the colours of the look there is now. }
    procedure SetUp(const AFont: String; ASize: Integer);
    { How tall it has to be for so many lines. }
    function HeightOf(ALines: Integer): Integer;
  end;

implementation

uses
  LCLType, udark, ulookcolors;

type
  TPenAttribute = class(TSynHighlighterAttributes)
  public
    Pen: TConsolePen;
  end;

{ ---- the pens ---- }

constructor TConsolePens.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FKnown := TFPList.Create;
  FPlain := TSynHighlighterAttributes.Create('Console', 'Console');
end;

destructor TConsolePens.Destroy;
begin
  Forget;
  FKnown.Free;
  FPlain.Free;
  inherited Destroy;
end;

procedure TConsolePens.Forget;
var
  I: Integer;
begin
  for I := 0 to FKnown.Count - 1 do
    TObject(FKnown[I]).Free;
  FKnown.Clear;
end;

class function TConsolePens.GetLanguageName: String;
begin
  Result := 'Console';
end;

procedure TConsolePens.SetLine(const NewValue: String; LineNumber: Integer);
begin
  inherited SetLine(NewValue, LineNumber);
  FRuns := FConsole.LineRuns(LineNumber);
  FRun := -1;
  FText := NewValue;
  FLength := Length(NewValue);
  Next;
end;

procedure TConsolePens.Next;
begin
  Inc(FRun);
end;

function TConsolePens.GetEol: Boolean;
begin
  { The text here may be older than the console, until the next update. }
  Result := (FRun > High(FRuns)) or (FRuns[FRun].Start > FLength);
end;

function TConsolePens.GetTokenPos: Integer;
begin
  if GetEol then
    Result := FLength
  else
    Result := FRuns[FRun].Start - 1;
end;

procedure TConsolePens.GetTokenEx(out TokenStart: PChar; out TokenLength: Integer);
begin
  TokenStart := PChar(FText) + GetTokenPos;
  TokenLength := 0;
  if GetEol then
    Exit;
  TokenLength := FRuns[FRun].Size;
  if GetTokenPos + TokenLength > FLength then
    TokenLength := FLength - GetTokenPos;
end;

function TConsolePens.GetToken: String;
var
  P: PChar;
  N: Integer;
begin
  GetTokenEx(P, N);
  SetString(Result, P, N);
end;

function TConsolePens.GetTokenKind: Integer;
begin
  Result := 0;
end;

function TConsolePens.GetDefaultAttribute(Index: Integer): TSynHighlighterAttributes;
begin
  Result := FPlain;
end;

function TConsolePens.GetTokenAttribute: TSynHighlighterAttributes;
var
  I: Integer;
  P: TConsolePen;
  A: TPenAttribute;
  L: TLookColors;
  Ink, Behind: TColor;
begin
  if GetEol then
    Exit(FPlain);
  P := FRuns[FRun].Pen;
  if (P.Fore = INK_NONE) and (P.Back = INK_NONE) and (P.Styles = []) then
    Exit(FPlain);
  for I := FKnown.Count - 1 downto 0 do
    if SamePen(TPenAttribute(FKnown[I]).Pen, P) then
      Exit(TPenAttribute(FKnown[I]));

  L := LookColors(DarkNow);
  Ink := L.Ink;
  Behind := L.Paper;
  if P.Fore <> INK_NONE then
    Ink := ConsoleColor(P.Fore, DarkNow);
  if P.Back <> INK_NONE then
    Behind := ConsoleColor(P.Back, DarkNow);
  if csFaint in P.Styles then
    Ink := Mixed(Ink, Behind, 0.4);

  A := TPenAttribute.Create('Console', 'Console');
  A.Pen := P;
  if csInverse in P.Styles then
  begin
    A.Foreground := Behind;
    A.Background := Ink;
  end
  else
  begin
    A.Foreground := Ink;
    if P.Back <> INK_NONE then
      A.Background := Behind;
  end;
  if csBold in P.Styles then
    A.Style := A.Style + [fsBold];
  if csItalic in P.Styles then
    A.Style := A.Style + [fsItalic];
  if csUnderline in P.Styles then
    A.Style := A.Style + [fsUnderline];
  FKnown.Add(A);
  Result := A;
end;

{ ---- the pane ---- }

constructor TConsoleView.CreateFor(AMenus: TComponent; AConsole: TPhosphorConsole);

  procedure Item(const ACaption: String; AClick: TNotifyEvent);
  var
    M: TMenuItem;
  begin
    M := TMenuItem.Create(AMenus);
    M.Caption := ACaption;
    M.OnClick := AClick;
    PopupMenu.Items.Add(M);
  end;

begin
  inherited Create(AMenus);
  FConsole := AConsole;
  FPens := TConsolePens.Create(Self);
  FPens.FConsole := AConsole;
  Highlighter := FPens;
  ReadOnly := True;
  Gutter.Visible := False;
  { A drawing with lines between its lines is broken. }
  ExtraLineSpacing := 0;
  Options := Options + [eoNoCaret, eoHideRightMargin] -
    [eoTrimTrailingSpaces, eoScrollPastEol, eoScrollPastEof, eoSmartTabs];
  PopupMenu := TPopupMenu.Create(AMenus);
  Item('&Copy', @CopyClick);
  Item('Select &All', @AllClick);
end;

destructor TConsoleView.Destroy;
begin
  Application.RemoveAsyncCalls(Self);
  Highlighter := nil;
  inherited Destroy;
end;

procedure TConsoleView.CopyClick(Sender: TObject);
begin
  CopyToClipboard;
end;

procedure TConsoleView.AllClick(Sender: TObject);
begin
  SelectAll;
end;

procedure TConsoleView.SetUp(const AFont: String; ASize: Integer);
begin
  Font.Name := AFont;
  Font.Size := ASize;
  DressEditor(Self);
  FPens.Forget;
  Invalidate;
end;

function TConsoleView.HeightOf(ALines: Integer): Integer;
begin
  Result := ALines * LineHeight + Height - ClientHeight + 4;
end;

procedure TConsoleView.Later;
begin
  if FAsked then
    Exit;
  FAsked := True;
  Application.QueueAsyncCall(@UpdateNow, 0);
end;

procedure TConsoleView.UpdateNow(Data: PtrInt);
begin
  FAsked := False;
  ShowConsole;
end;

procedure TConsoleView.ShowConsole;
var
  Gone, I: Integer;
  S: String;
begin
  FConsole.TakeChanges(Gone, I);
  BeginUpdate(False);
  try
    while (Gone > 0) and (Lines.Count > 0) do
    begin
      Lines.Delete(0);
      Dec(Gone);
    end;
    while Lines.Count > FConsole.Count do
      Lines.Delete(Lines.Count - 1);
    if I > Lines.Count then
      I := Lines.Count;
    while I < FConsole.Count do
    begin
      S := FConsole.LineText(I);
      if I >= Lines.Count then
        Lines.Add(S)
      else if Lines[I] <> S then
        Lines[I] := S;
      Inc(I);
    end;
  finally
    EndUpdate;
  end;
  { What changed may be only a colour, and SynEdit looks at the text. }
  Invalidate;
  TopLine := Lines.Count - LinesInWindow + 1;
end;

end.
