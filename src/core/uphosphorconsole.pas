unit uphosphorconsole;

{ What a program drew on its console, as lines of coloured cells.

  UNTIL 2026-12-31 THE OUTPUT PANE WAS A MEMO AND NOTHING ELSE, and examples/crt_demo.bas
  arrived there as one line of `[2J[H[?25l[1;3H`. The CRT package of Phosphor hands its
  control back as ANSI text and the program prints it (host/packages/PhosphorCrtLib.pas), so
  what is missing on this side is a terminal: something with a cursor.

  THREE PARTS, IN THIS ORDER, and FTop and FEnd are where they meet:

    what went by | the screen of the program | what was said under it

  The screen begins under the line that says the program was started, so clearing it never
  takes a note of the editor. While a program only prints, whatever else is said -- a note, a
  line of stderr -- goes where it happened, and the screen begins again after it. Once the
  program has moved the cursor there is a drawing, and those lines wait UNDER it: put at the
  cursor they would be written over, and would break the drawing first.

  WHERE IT IS NOT A TERMINAL. A line is as long as what was printed in it and never wraps,
  because the pane has a scroll bar and a diagnostic is easier to read whole. The screen has
  30 rows, and grows to the row that a program asks for, up to 60. Blinking is not drawn.
  A sequence nobody here knows is dropped, and never shown.

  No window here, so phosphoridetest pins all of it. uconsoleview shows it.

  MIT License. Copyright (c) 2026 Andre Murta. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

const
  CONSOLE_ROWS = 30;
  CONSOLE_MOST_ROWS = 60;
  { How far a clear paints when it has a colour behind it, and the last column that a
    sequence can ask for. }
  CONSOLE_COLUMNS = 120;
  CONSOLE_MOST_COLUMNS = 1000;

  { A colour is one of these, 0 to 15, or $RRGGBB with INK_RGB added. }
  INK_NONE = -1;
  INK_RGB = $1000000;

type
  TConsoleStyle = (csBold, csFaint, csItalic, csUnderline, csInverse);
  TConsoleStyles = set of TConsoleStyle;

  TConsolePen = record
    Fore, Back: LongInt;
    Styles: TConsoleStyles;
  end;

  { Code 0 is the second half of a wide character. More is what combines with it. }
  TConsoleCell = record
    Code: LongWord;
    Pen: TConsolePen;
    More: String;
  end;

  TConsoleLine = record
    Cells: array of TConsoleCell;
    Count: Integer;
  end;

  { AStart is from 1, and both count bytes of LineText. }
  TConsoleRun = record
    Start, Size: Integer;
    Pen: TConsolePen;
  end;
  TConsoleRuns = array of TConsoleRun;

  { TPhosphorConsole }

  TPhosphorConsole = class
  private
    FLines: array of TConsoleLine;
    FCount, FMost: Integer;
    FTop, FEnd: Integer;
    FRow, FCol, FRows: Integer;
    FSavedRow, FSavedCol: Integer;
    FPen: TConsolePen;
    { The beginning of a character or of a sequence, whose rest has not come. }
    FPending: String;
    FAddressed, FDrawn, FReturned: Boolean;
    { The last line said under the screen has no end yet. }
    FSaidOpen: Boolean;
    FDirty, FDropped: Integer;
    procedure InsertLine(AIndex: Integer);
    procedure RemoveLines(AIndex, AHowMany: Integer);
    procedure Changed(AIndex: Integer);
    procedure NeedLine;
    procedure PutCode(ACode: LongWord);
    procedure Blank(AIndex, AFrom, ATo: Integer);
    procedure EraseInLine(AHow: Integer);
    procedure EraseInScreen(AHow: Integer);
    procedure LineFeed;
    procedure MoveTo(ARow, ACol: Integer);
    procedure Control(AFinal: Char; const AParams: String);
    procedure SetPen(const AParams: String);
    function Escape(const AText: String; AAt: Integer): Integer;
    procedure Trim;
  public
    constructor Create(AMost: Integer);
    procedure Clear;
    { A program is about to start: its screen begins at the next line. }
    procedure StartRun;
    { What the program printed. AEndsLine: the line break was taken off it. }
    procedure Print(const AText: String; AEndsLine: Boolean);
    { What somebody else says: the editor, or the stderr of the program. }
    procedure Say(const AText: String; AEndsLine: Boolean);
    { Reads and forgets what changed since the last time: how many lines went from the
      beginning, and the first that is not the same, counted after that. }
    procedure TakeChanges(out ADropped, AFirst: Integer);

    function LineText(AIndex: Integer): String;
    function LineRuns(AIndex: Integer): TConsoleRuns;
    property Count: Integer read FCount;
    { The first line of the screen. }
    property Top: Integer read FTop;
    { It moved the cursor or cleared: there is a drawing. }
    property Addressed: Boolean read FAddressed;
    { It did anything that lines of plain text cannot show. }
    property Drawn: Boolean read FDrawn;
  end;

function SamePen(const A, B: TConsolePen): Boolean;

{ Is there anything here that a pane of lines cannot show? The runner asks: such a text is
  handed over at once, because an animation is a line that never ends. }
function DrawsOnScreen(const AText: String): Boolean;

implementation

const
  NO_PEN: TConsolePen = (Fore: INK_NONE; Back: INK_NONE; Styles: []);
  BAD_CODE = $FFFD;
  { Past this an escape sequence is not one, and stops being waited for. }
  LONGEST_SEQUENCE = 4096;

function SamePen(const A, B: TConsolePen): Boolean;
begin
  Result := (A.Fore = B.Fore) and (A.Back = B.Back) and (A.Styles = B.Styles);
end;

function DrawsOnScreen(const AText: String): Boolean;
var
  I: Integer;
begin
  for I := 1 to Length(AText) do
    case AText[I] of
      #27, #8:
        Exit(True);
      { One that is last may be half of a line break. }
      #13:
        if (I < Length(AText)) and not (AText[I + 1] in [#10, #13]) then
          Exit(True);
    end;
  Result := False;
end;

function Utf8Of(ACode: LongWord): String;
begin
  if ACode < $80 then
    Result := Chr(ACode)
  else if ACode < $800 then
    Result := Chr($C0 or (ACode shr 6)) + Chr($80 or (ACode and $3F))
  else if ACode < $10000 then
    Result := Chr($E0 or (ACode shr 12)) + Chr($80 or ((ACode shr 6) and $3F)) +
      Chr($80 or (ACode and $3F))
  else
    Result := Chr($F0 or (ACode shr 18)) + Chr($80 or ((ACode shr 12) and $3F)) +
      Chr($80 or ((ACode shr 6) and $3F)) + Chr($80 or (ACode and $3F));
end;

{ The character at AAt and how many bytes it takes; 0 when its rest has not come. }
function ReadCode(const AText: String; AAt: Integer; out ACode: LongWord): Integer;
var
  Size, I: Integer;
  B: Byte;
begin
  B := Ord(AText[AAt]);
  ACode := B;
  if B < $80 then
    Exit(1);
  case B of
    $C2..$DF: begin Size := 2; ACode := B and $1F; end;
    $E0..$EF: begin Size := 3; ACode := B and $0F; end;
    $F0..$F4: begin Size := 4; ACode := B and $07; end;
  else
    ACode := BAD_CODE;
    Exit(1);
  end;
  for I := 1 to Size - 1 do
  begin
    if AAt + I > Length(AText) then
      Exit(0);
    B := Ord(AText[AAt + I]);
    if (B and $C0) <> $80 then
    begin
      ACode := BAD_CODE;
      Exit(I);
    end;
    ACode := (ACode shl 6) or (B and $3F);
  end;
  if (ACode > $10FFFF) or ((ACode >= $D800) and (ACode <= $DFFF)) or
     ((Size = 3) and (ACode < $800)) or ((Size = 4) and (ACode < $10000)) then
    ACode := BAD_CODE;
  Result := Size;
end;

{ How many columns: 0 for what goes over the character before it. }
function WidthOf(ACode: LongWord): Integer;
begin
  case ACode of
    $0300..$036F, $200B..$200F, $20D0..$20FF, $FE00..$FE0F, $1F3FB..$1F3FF:
      Result := 0;
    $1100..$115F, $2E80..$303E, $3041..$33FF, $3400..$4DBF, $4E00..$9FFF, $A000..$A4CF,
    $AC00..$D7A3, $F900..$FAFF, $FE30..$FE6F, $FF00..$FF60, $FFE0..$FFE6,
    $1F300..$1F3FA, $1F400..$1F64F, $1F680..$1F6FF, $1F900..$1F9FF, $20000..$3FFFD:
      Result := 2;
  else
    Result := 1;
  end;
end;

{ ---- the lines ---- }

constructor TPhosphorConsole.Create(AMost: Integer);
begin
  inherited Create;
  FMost := AMost;
  Clear;
end;

procedure TPhosphorConsole.Clear;
begin
  FLines := nil;
  FCount := 0;
  FTop := 0;
  FEnd := 0;
  FDirty := 0;
  FDropped := 0;
  FDrawn := False;
  StartRun;
end;

procedure TPhosphorConsole.StartRun;
begin
  FTop := FCount;
  FEnd := FCount;
  FRow := 0;
  FCol := 0;
  FRows := CONSOLE_ROWS;
  FSavedRow := 0;
  FSavedCol := 0;
  FPen := NO_PEN;
  FPending := '';
  FAddressed := False;
  FReturned := False;
  FSaidOpen := False;
end;

procedure TPhosphorConsole.Changed(AIndex: Integer);
begin
  if AIndex < FDirty then
    FDirty := AIndex;
end;

procedure TPhosphorConsole.InsertLine(AIndex: Integer);
var
  I: Integer;
begin
  if FCount = Length(FLines) then
    SetLength(FLines, FCount * 2 + 64);
  for I := FCount downto AIndex + 1 do
    FLines[I] := FLines[I - 1];
  FLines[AIndex] := Default(TConsoleLine);
  Inc(FCount);
  Changed(AIndex);
end;

procedure TPhosphorConsole.RemoveLines(AIndex, AHowMany: Integer);
var
  I: Integer;
begin
  if AHowMany <= 0 then
    Exit;
  for I := AIndex to FCount - AHowMany - 1 do
    FLines[I] := FLines[I + AHowMany];
  for I := FCount - AHowMany to FCount - 1 do
    FLines[I] := Default(TConsoleLine);
  Dec(FCount, AHowMany);
  Changed(AIndex);
end;

{ In lots, or each new line of a long run would move all the others. }
procedure TPhosphorConsole.Trim;
var
  Excess, N, Was: Integer;
begin
  if FCount <= FMost + FMost div 10 then
    Exit;
  Excess := FCount - FMost;
  N := Excess;
  if N > FTop then
    N := FTop;
  if N > 0 then
  begin
    { The lines that stay are the same ones, so what changed is counted from where it was. }
    Was := FDirty - N;
    RemoveLines(0, N);
    FDirty := Was;
    if FDirty < 0 then
      FDirty := 0;
    Dec(FTop, N);
    Dec(FEnd, N);
    Inc(FDropped, N);
    Dec(Excess, N);
  end;
  if Excess > FCount - FEnd then
    Excess := FCount - FEnd;
  RemoveLines(FEnd, Excess);
end;

procedure TPhosphorConsole.TakeChanges(out ADropped, AFirst: Integer);
begin
  ADropped := FDropped;
  AFirst := FDirty;
  FDropped := 0;
  FDirty := FCount;
end;

function TPhosphorConsole.LineText(AIndex: Integer): String;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to FLines[AIndex].Count - 1 do
    if FLines[AIndex].Cells[I].Code <> 0 then
      Result := Result + Utf8Of(FLines[AIndex].Cells[I].Code) + FLines[AIndex].Cells[I].More;
end;

function TPhosphorConsole.LineRuns(AIndex: Integer): TConsoleRuns;
var
  I, N, At, Size: Integer;
begin
  Result := nil;
  if (AIndex < 0) or (AIndex >= FCount) then
    Exit;
  N := 0;
  At := 1;
  for I := 0 to FLines[AIndex].Count - 1 do
    with FLines[AIndex].Cells[I] do
    begin
      if Code = 0 then
        Continue;
      Size := Length(Utf8Of(Code)) + Length(More);
      if (N = 0) or not SamePen(Result[N - 1].Pen, Pen) then
      begin
        if N = Length(Result) then
          SetLength(Result, N * 2 + 4);
        Result[N].Start := At;
        Result[N].Size := 0;
        Result[N].Pen := Pen;
        Inc(N);
      end;
      Inc(Result[N - 1].Size, Size);
      Inc(At, Size);
    end;
  SetLength(Result, N);
end;

{ ---- the screen ---- }

{ The line of the cursor exists only once something is written in it. }
procedure TPhosphorConsole.NeedLine;
begin
  while FEnd <= FTop + FRow do
  begin
    InsertLine(FEnd);
    Inc(FEnd);
  end;
end;

{ Columns AFrom to ATo - 1 with nothing in them but the colour that is behind. }
procedure TPhosphorConsole.Blank(AIndex, AFrom, ATo: Integer);
var
  I: Integer;
begin
  with FLines[AIndex] do
  begin
    if ATo > Length(Cells) then
      SetLength(Cells, ATo * 2);
    for I := Count to AFrom - 1 do
    begin
      Cells[I].Code := 32;
      Cells[I].More := '';
      Cells[I].Pen := NO_PEN;
    end;
    for I := AFrom to ATo - 1 do
    begin
      Cells[I].Code := 32;
      Cells[I].More := '';
      Cells[I].Pen := NO_PEN;
      Cells[I].Pen.Back := FPen.Back;
    end;
    if ATo > Count then
      Count := ATo;
  end;
  Changed(AIndex);
end;

procedure TPhosphorConsole.PutCode(ACode: LongWord);
var
  Wide, L, I: Integer;
begin
  if FReturned and (FCol = 0) then
    FDrawn := True;
  FReturned := False;
  NeedLine;
  L := FTop + FRow;
  Wide := WidthOf(ACode);
  if Wide = 0 then
  begin
    I := FCol - 1;
    if (I > 0) and (I < FLines[L].Count) and (FLines[L].Cells[I].Code = 0) then
      Dec(I);
    if (I >= 0) and (I < FLines[L].Count) then
      FLines[L].Cells[I].More := FLines[L].Cells[I].More + Utf8Of(ACode);
    Changed(L);
    Exit;
  end;
  with FLines[L] do
  begin
    if FCol + Wide > Length(Cells) then
      SetLength(Cells, (FCol + Wide) * 2 + 16);
    for I := Count to FCol - 1 do
    begin
      Cells[I].Code := 32;
      Cells[I].More := '';
      Cells[I].Pen := NO_PEN;
    end;
    { Half of a wide character is nothing: the other half becomes a space. }
    if (FCol < Count) and (FCol > 0) and (Cells[FCol].Code = 0) then
      Cells[FCol - 1].Code := 32;
    if (FCol + Wide < Count) and (Cells[FCol + Wide].Code = 0) then
      Cells[FCol + Wide].Code := 32;
    for I := 0 to Wide - 1 do
    begin
      Cells[FCol + I].Code := 0;
      Cells[FCol + I].More := '';
      Cells[FCol + I].Pen := FPen;
    end;
    Cells[FCol].Code := ACode;
    if FCol + Wide > Count then
      Count := FCol + Wide;
  end;
  Inc(FCol, Wide);
  Changed(L);
end;

procedure TPhosphorConsole.LineFeed;
begin
  NeedLine;
  FCol := 0;
  FReturned := False;
  if FRow < FRows - 1 then
    Inc(FRow)
  else
    { The first line of the screen becomes one of those that went by. }
    Inc(FTop);
  Trim;
end;

procedure TPhosphorConsole.MoveTo(ARow, ACol: Integer);
begin
  if ARow < 0 then
    ARow := 0;
  if ARow > CONSOLE_MOST_ROWS - 1 then
    ARow := CONSOLE_MOST_ROWS - 1;
  if ARow >= FRows then
    FRows := ARow + 1;
  if ACol < 0 then
    ACol := 0;
  if ACol > CONSOLE_MOST_COLUMNS - 1 then
    ACol := CONSOLE_MOST_COLUMNS - 1;
  FRow := ARow;
  FCol := ACol;
  FReturned := False;
end;

procedure TPhosphorConsole.EraseInLine(AHow: Integer);
var
  L, Last: Integer;
begin
  L := FTop + FRow;
  if L >= FEnd then
  begin
    if FPen.Back = INK_NONE then
      Exit;
    NeedLine;
  end;
  if AHow = 1 then
    Last := FCol + 1
  else
    Last := CONSOLE_COLUMNS;
  if AHow = 0 then
  begin
    if FLines[L].Count > FCol then
      FLines[L].Count := FCol;
    if (FPen.Back <> INK_NONE) and (FCol < Last) then
      Blank(L, FCol, Last);
  end
  else if AHow = 1 then
    Blank(L, 0, Last)
  else
  begin
    FLines[L].Count := 0;
    if FPen.Back <> INK_NONE then
      Blank(L, 0, Last);
  end;
  Changed(L);
end;

procedure TPhosphorConsole.EraseInScreen(AHow: Integer);
var
  WasRow, WasCol, R, First, Last: Integer;
begin
  WasRow := FRow;
  WasCol := FCol;
  if AHow = 0 then
  begin
    EraseInLine(0);
    First := FRow + 1;
    Last := FRows - 1;
  end
  else if AHow = 1 then
  begin
    EraseInLine(1);
    First := 0;
    Last := FRow - 1;
  end
  else
  begin
    First := 0;
    Last := FRows - 1;
  end;
  if (AHow <> 1) and (FPen.Back = INK_NONE) then
  begin
    { Nothing to show there: the lines go, and what was said under them comes up. }
    if FEnd > FTop + First then
    begin
      RemoveLines(FTop + First, FEnd - FTop - First);
      FEnd := FTop + First;
    end;
  end
  else
    for R := First to Last do
    begin
      FRow := R;
      FCol := 0;
      EraseInLine(2);
    end;
  FRow := WasRow;
  FCol := WasCol;
end;

procedure TPhosphorConsole.SetPen(const AParams: String);
const
  STEPS: array[0..5] of Byte = (0, 95, 135, 175, 215, 255);
var
  P: TStringArray;
  I, N: Integer;

  function Value(AIndex: Integer): Integer;
  begin
    if AIndex > High(P) then
      Exit(0);
    Result := StrToIntDef(P[AIndex], 0);
  end;

  { 38 and 48 bring their colour in the numbers after them. }
  function Long: LongInt;
  begin
    Result := INK_NONE;
    if Value(I + 1) = 5 then
    begin
      N := Value(I + 2) and 255;
      Inc(I, 2);
      if N < 16 then
        Result := N
      else if N < 232 then
      begin
        Dec(N, 16);
        Result := INK_RGB or (STEPS[N div 36] shl 16) or (STEPS[(N div 6) mod 6] shl 8) or STEPS[N mod 6];
      end
      else
        Result := INK_RGB or ((8 + (N - 232) * 10) * $010101);
    end
    else if Value(I + 1) = 2 then
    begin
      Result := INK_RGB or ((Value(I + 2) and 255) shl 16) or ((Value(I + 3) and 255) shl 8) or
        (Value(I + 4) and 255);
      Inc(I, 4);
    end;
  end;

begin
  P := AParams.Split([';', ':']);
  if Length(P) = 0 then
  begin
    FPen := NO_PEN;
    Exit;
  end;
  I := 0;
  while I <= High(P) do
  begin
    N := Value(I);
    case N of
      0: FPen := NO_PEN;
      1: Include(FPen.Styles, csBold);
      2: Include(FPen.Styles, csFaint);
      3: Include(FPen.Styles, csItalic);
      4: Include(FPen.Styles, csUnderline);
      7: Include(FPen.Styles, csInverse);
      22: FPen.Styles := FPen.Styles - [csBold, csFaint];
      23: Exclude(FPen.Styles, csItalic);
      24: Exclude(FPen.Styles, csUnderline);
      27: Exclude(FPen.Styles, csInverse);
      30..37: FPen.Fore := N - 30;
      38: FPen.Fore := Long;
      39: FPen.Fore := INK_NONE;
      40..47: FPen.Back := N - 40;
      48: FPen.Back := Long;
      49: FPen.Back := INK_NONE;
      90..97: FPen.Fore := N - 90 + 8;
      100..107: FPen.Back := N - 100 + 8;
    end;
    Inc(I);
  end;
end;

procedure TPhosphorConsole.Control(AFinal: Char; const AParams: String);
var
  P: TStringArray;

  { A number that is not there, and for a movement a zero, is ADefault. }
  function Value(AIndex, ADefault: Integer): Integer;
  begin
    Result := 0;
    if AIndex <= High(P) then
      Result := StrToIntDef(P[AIndex], 0);
    if Result <= 0 then
      Result := ADefault;
    if Result > 9999 then
      Result := 9999;
  end;

begin
  { Showing and hiding the cursor, and the other modes of a terminal. }
  if (AParams <> '') and (AParams[1] in ['<'..'?']) then
    Exit;
  if AFinal = 'm' then
  begin
    SetPen(AParams);
    Exit;
  end;
  P := AParams.Split([';']);
  if not (AFinal in ['A'..'H', 'J', 'K', 'd', 'f', 's', 'u']) then
    Exit;
  if not (AFinal in ['C', 'D', 'G', 'K', 's']) then
    FAddressed := True;
  case AFinal of
    'A': MoveTo(FRow - Value(0, 1), FCol);
    { Down never makes the screen taller; only a row that is named does. }
    'B': if FRow + Value(0, 1) < FRows then MoveTo(FRow + Value(0, 1), FCol)
         else MoveTo(FRows - 1, FCol);
    'C': MoveTo(FRow, FCol + Value(0, 1));
    'D': MoveTo(FRow, FCol - Value(0, 1));
    'E': if FRow + Value(0, 1) < FRows then MoveTo(FRow + Value(0, 1), 0)
         else MoveTo(FRows - 1, 0);
    'F': MoveTo(FRow - Value(0, 1), 0);
    'G': MoveTo(FRow, Value(0, 1) - 1);
    'd': MoveTo(Value(0, 1) - 1, FCol);
    'H', 'f': MoveTo(Value(0, 1) - 1, Value(1, 1) - 1);
    'J': EraseInScreen(Value(0, 0));
    'K': EraseInLine(Value(0, 0));
    's': begin FSavedRow := FRow; FSavedCol := FCol; end;
    'u': MoveTo(FSavedRow, FSavedCol);
  end;
end;

{ The sequence that begins at AAt, and how many bytes it has; 0 when its end has not come. }
function TPhosphorConsole.Escape(const AText: String; AAt: Integer): Integer;
var
  I: Integer;
begin
  FDrawn := True;
  if AAt = Length(AText) then
    Exit(0);
  case AText[AAt + 1] of
    '[':
      begin
        I := AAt + 2;
        while (I <= Length(AText)) and (AText[I] in [#32..#63]) do
          Inc(I);
        if I > Length(AText) then
        begin
          if I - AAt > LONGEST_SEQUENCE then
            Exit(I - AAt);
          Exit(0);
        end;
        { Anything else in the middle: the sequence is broken, and what broke it is text. }
        if not (AText[I] in [#64..#126]) then
          Exit(I - AAt);
        Control(AText[I], Copy(AText, AAt + 2, I - AAt - 2));
        Result := I - AAt + 1;
      end;
    { A title and the like: up to a bell or to ESC \. }
    ']', 'P', '_', '^':
      begin
        for I := AAt + 2 to Length(AText) do
          if AText[I] = #7 then
            Exit(I - AAt + 1)
          else if (AText[I] = '\') and (AText[I - 1] = #27) then
            Exit(I - AAt + 1);
        if Length(AText) - AAt > LONGEST_SEQUENCE then
          Exit(Length(AText) - AAt + 1);
        Result := 0;
      end;
    '7':
      begin
        FSavedRow := FRow;
        FSavedCol := FCol;
        Result := 2;
      end;
    '8':
      begin
        FAddressed := True;
        MoveTo(FSavedRow, FSavedCol);
        Result := 2;
      end;
    #32..#47:
      if AAt + 2 > Length(AText) then
        Result := 0
      else
        Result := 3;
    #48..#54, #57..#79, #81..#90, #96..#126:
      Result := 2;
  else
    Result := 1;
  end;
end;

procedure TPhosphorConsole.Print(const AText: String; AEndsLine: Boolean);
var
  S: String;
  At, Size, Stop: Integer;
  Code: LongWord;
begin
  FSaidOpen := False;
  S := FPending + AText;
  FPending := '';
  At := 1;
  while At <= Length(S) do
  begin
    Size := 1;
    case S[At] of
      #27: Size := Escape(S, At);
      #10: LineFeed;
      #13:
        begin
          FCol := 0;
          FReturned := True;
        end;
      #8:
        begin
          FDrawn := True;
          if FCol > 0 then
            Dec(FCol);
        end;
      #9:
        begin
          Stop := (FCol div 8 + 1) * 8;
          while FCol < Stop do
            PutCode(32);
        end;
      #0..#7, #11, #12, #14..#26, #28..#31, #127: ;
    else
      Size := ReadCode(S, At, Code);
      if Size > 0 then
        PutCode(Code);
    end;
    if Size = 0 then
    begin
      FPending := Copy(S, At, MaxInt);
      Break;
    end;
    Inc(At, Size);
  end;
  if AEndsLine then
  begin
    { Half a character at the end of a line has no other half to wait for. }
    if (FPending <> '') and (FPending[1] <> #27) then
      PutCode(BAD_CODE);
    FPending := '';
    LineFeed;
  end;
end;

procedure TPhosphorConsole.Say(const AText: String; AEndsLine: Boolean);
var
  I, At, Size: Integer;
  Code: LongWord;
begin
  if not (FSaidOpen and (FCount > 0)) then
    InsertLine(FCount);
  with FLines[FCount - 1] do
  begin
    I := Count;
    SetLength(Cells, I + Length(AText));
    At := 1;
    while At <= Length(AText) do
    begin
      Size := ReadCode(AText, At, Code);
      if Size = 0 then
      begin
        Size := Length(AText);
        Code := BAD_CODE;
      end;
      Inc(At, Size);
      if Code = 9 then
        Code := 32;
      if (Code < 32) or (Code = 127) then
        Continue;
      if (WidthOf(Code) = 0) and (I > 0) then
      begin
        Cells[I - 1].More := Cells[I - 1].More + Utf8Of(Code);
        Continue;
      end;
      Cells[I].Code := Code;
      Cells[I].More := '';
      Cells[I].Pen := NO_PEN;
      Inc(I);
    end;
    Count := I;
  end;
  Changed(FCount - 1);
  if not FAddressed then
  begin
    { Only printing: the program goes on after this. }
    FTop := FCount;
    FEnd := FCount;
    FRow := 0;
    FCol := 0;
  end;
  FSaidOpen := not AEndsLine;
  Trim;
end;

end.
