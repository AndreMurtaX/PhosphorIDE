unit uaitalkview;

{ THE CONVERSATION ON THE SCREEN. The person at the left, the assistant at the right, and
  between them, without a card, what the editor did. Painted here, because no control of the
  LCL shows words of several styles that wrap, on every platform. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Forms, Controls, Graphics, StdCtrls, Menus, LCLType, uaitalk;

type
  TTalkView = class(TCustomControl)
  private
    type
      TLook = (loPlain, loStrong, loCode);
      TPiece = record
        X, Y: Integer;         // from the corner of the card
        Look: TLook;
        Text: String;
      end;
      TCard = record
        Left, Top, Width, Height: Integer;
        Who: TSpeaker;
        Pieces: array of TPiece;
      end;
    var
      FTalk: TTalk;
      FWelcome, FMono: String;
      FDark, FStale, FAtEnd: Boolean;
      FCards: array of TCard;
      FHeight, FLine: Integer;
      FBar: TScrollBar;
      FMenu: TPopupMenu;
      FCopyOne: TMenuItem;
      FUnder: Integer;         // the card under the mouse when the menu came
    procedure Look(ALook: TLook);
    procedure LayOut;
    procedure LayCard(var ACard: TCard; const AWords: String; AMost: Integer);
    procedure SetTalk(ATalk: TTalk);
    procedure SetDark(ADark: Boolean);
    procedure SetWelcome(const AWords: String);
    procedure SetMono(const AName: String);
    procedure BarChange(Sender: TObject);
    procedure MenuPopup(Sender: TObject);
    procedure CopyOneClick(Sender: TObject);
    procedure CopyAllClick(Sender: TObject);
    procedure MoveBy(ADelta: Integer);
  protected
    procedure Paint; override;
    procedure Resize; override;
    procedure FontChanged(Sender: TObject); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint): Boolean; override;
  public
    constructor Create(AOwner: TComponent); override;
    { The talk has something else to show. }
    procedure Refresh;
    procedure GoToEnd;
    property Talk: TTalk read FTalk write SetTalk;
    { What is shown while nothing was said. }
    property Welcome: String read FWelcome write SetWelcome;
    property Dark: Boolean read FDark write SetDark;
    property Mono: String read FMono write SetMono;
  end;

implementation

uses
  Math, Clipbrd, LazUTF8;

resourcestring
  SCopyOne = 'Copy This Message';
  SCopyAll = 'Copy the Whole Conversation';

constructor TTalkView.Create(AOwner: TComponent);
var
  Item: TMenuItem;
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque];
  DoubleBuffered := True;
  TabStop := True;
  FMono := 'Courier New';
  FStale := True;
  FAtEnd := True;
  FBar := TScrollBar.Create(Self);
  FBar.Kind := sbVertical;
  FBar.Align := alRight;
  FBar.TabStop := False;
  FBar.Parent := Self;
  FBar.OnChange := @BarChange;
  FMenu := TPopupMenu.Create(Self);
  FMenu.OnPopup := @MenuPopup;
  FCopyOne := TMenuItem.Create(FMenu);
  FCopyOne.Caption := SCopyOne;
  FCopyOne.OnClick := @CopyOneClick;
  FMenu.Items.Add(FCopyOne);
  Item := TMenuItem.Create(FMenu);
  Item.Caption := SCopyAll;
  Item.OnClick := @CopyAllClick;
  FMenu.Items.Add(Item);
  PopupMenu := FMenu;
end;

procedure TTalkView.Refresh;
begin
  FStale := True;
  Invalidate;
end;

procedure TTalkView.GoToEnd;
begin
  FAtEnd := True;
  Refresh;
end;

procedure TTalkView.SetTalk(ATalk: TTalk);
begin
  FTalk := ATalk;
  GoToEnd;
end;

procedure TTalkView.SetDark(ADark: Boolean);
begin
  FDark := ADark;
  Invalidate;
end;

procedure TTalkView.SetWelcome(const AWords: String);
begin
  if AWords = FWelcome then
    Exit;
  FWelcome := AWords;
  Refresh;
end;

procedure TTalkView.SetMono(const AName: String);
begin
  FMono := AName;
  Refresh;
end;

procedure TTalkView.Look(ALook: TLook);
begin
  Canvas.Font.Assign(Font);
  if ALook = loStrong then
    Canvas.Font.Style := [fsBold];
  if ALook = loCode then
    Canvas.Font.Name := FMono;
end;

procedure TTalkView.LayCard(var ACard: TCard; const AWords: String; AMost: Integer);
var
  Lines: TStringArray;
  Line, Word: String;
  X, Y, Widest, N, From, I: Integer;
  Now: TLook;
  Fence: Boolean;

  procedure Place(const AText: String; AWidth: Integer);
  begin
    if N = Length(ACard.Pieces) then
      SetLength(ACard.Pieces, N * 2 + 8);
    ACard.Pieces[N].X := X;
    ACard.Pieces[N].Y := Y;
    ACard.Pieces[N].Look := Now;
    ACard.Pieces[N].Text := AText;
    Inc(N);
    Inc(X, AWidth);
    if X > Widest then
      Widest := X;
  end;

  procedure Break_;
  begin
    X := 0;
    Inc(Y, FLine);
  end;

  { As much as fits, and the rest in the next lines. }
  procedure Put(AText: String);
  var
    W, L, Few, Many: Integer;
  begin
    while AText <> '' do
    begin
      W := Canvas.TextWidth(AText);
      if X + W <= AMost then
      begin
        Place(AText, W);
        Exit;
      end;
      if (X > 0) and (Now <> loCode) then
      begin
        Break_;
        AText := TrimLeft(AText);
        Continue;
      end;
      { One word that is wider than the card. }
      Few := 1;
      Many := UTF8Length(AText);
      while Few < Many do
      begin
        L := (Few + Many + 1) div 2;
        if X + Canvas.TextWidth(UTF8Copy(AText, 1, L)) <= AMost then
          Few := L
        else
          Many := L - 1;
      end;
      if (Few = 1) and (X > 0) then
      begin
        Break_;
        Continue;
      end;
      Word := UTF8Copy(AText, 1, Few);
      Place(Word, Canvas.TextWidth(Word));
      Delete(AText, 1, Length(Word));
      if AText <> '' then
        Break_;
    end;
  end;

  procedure Turn(ALook: TLook);
  begin
    if Now = ALook then
      Now := loPlain
    else
      Now := ALook;
    Look(Now);
  end;

begin
  N := 0;
  X := 0;
  Y := 0;
  Widest := 0;
  Fence := False;
  ACard.Pieces := nil;
  Lines := AWords.Split([#10]);
  for Line in Lines do
  begin
    if Copy(TrimLeft(Line), 1, 3) = '```' then
    begin
      Fence := not Fence;
      Continue;
    end;
    Now := loPlain;
    if Fence then
      Now := loCode;
    Look(Now);
    if Fence then
      Put(StringReplace(Line, #9, '    ', [rfReplaceAll]))
    else
    begin
      From := 1;
      I := 1;
      while I <= Length(Line) do
        { Only where the mark is closed in the same line. }
        if (Line[I] = '`') and ((Now = loCode) or (Pos('`', Line, I + 1) > 0)) then
        begin
          Put(Copy(Line, From, I - From));
          Turn(loCode);
          Inc(I);
          From := I;
        end
        else if (Now <> loCode) and (Copy(Line, I, 2) = '**') and
          ((Now = loStrong) or (Pos('**', Line, I + 2) > I + 2)) then
        begin
          Put(Copy(Line, From, I - From));
          Turn(loStrong);
          Inc(I, 2);
          From := I;
        end
        else if (Line[I] = ' ') and (I < Length(Line)) and (Line[I + 1] <> ' ') then
        begin
          Put(Copy(Line, From, I - From + 1));
          Inc(I);
          From := I;
        end
        else
          Inc(I);
      Put(Copy(Line, From, MaxInt));
    end;
    Break_;
  end;
  SetLength(ACard.Pieces, N);
  ACard.Width := Widest;
  ACard.Height := Y;
end;

procedure TTalkView.LayOut;
var
  I, Pad, Gap, Room, Y, Count: Integer;
  S: TSpoken;
begin
  FStale := False;
  Look(loPlain);
  FLine := Canvas.TextHeight('Ag') + 2;
  Look(loCode);
  FLine := Max(FLine, Canvas.TextHeight('Ag') + 2);
  Pad := FLine div 2;
  Gap := FLine div 2;
  Room := Max(FLine * 4, ClientWidth - FBar.Width - 2 * Gap);
  Count := 0;
  if FTalk <> nil then
    Count := FTalk.Count;
  FCards := nil;
  SetLength(FCards, Max(Count, 1));
  Y := Gap;
  for I := 0 to High(FCards) do
  begin
    S := Default(TSpoken);
    if I < Count then
      S := FTalk[I]
    else
      S.Words := FWelcome;
    if S.Files <> '' then
      S.Words := S.Words + #10'[' + S.Files + ']';
    FCards[I].Who := S.Who;
    FCards[I].Top := Y;
    if S.Who = spEditor then
    begin
      LayCard(FCards[I], S.Words, Room);
      FCards[I].Left := Gap;
      FCards[I].Width := Room;
    end
    else
    begin
      LayCard(FCards[I], S.Words, Room * 9 div 10 - 2 * Pad);
      Inc(FCards[I].Width, 2 * Pad);
      Inc(FCards[I].Height, 2 * Pad);
      FCards[I].Left := Gap;
      if S.Who = spAssistant then
        FCards[I].Left := Gap + Room - FCards[I].Width;
    end;
    Inc(Y, FCards[I].Height + Gap);
  end;
  FHeight := Y;
  I := FBar.Position;
  if FAtEnd then
    I := FHeight;
  FBar.OnChange := nil;
  FBar.SetParams(EnsureRange(I, 0, Max(0, FHeight - ClientHeight)), 0,
    Max(FHeight, ClientHeight), ClientHeight);
  FBar.LargeChange := Max(1, ClientHeight - FLine);
  FBar.SmallChange := FLine;
  FBar.OnChange := @BarChange;
  FBar.Enabled := FHeight > ClientHeight;
end;

procedure TTalkView.Paint;
const
  { Of what is behind, of a card of the person, of one of the assistant, of the words, of
    what the editor says. As $BBGGRR. }
  Inks: array[Boolean, 0..4] of TColor = (
    ($FFFFFF, $FBEFE1, $F0F0F0, $1E1E1E, $5F5F5F),
    ($1E1E1E, $5A3E1F, $343434, $E8E8E8, $ACACAC));
var
  I, K, Y, Pad: Integer;
  C: TCard;
begin
  if FStale then
    LayOut;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := Inks[FDark, 0];
  Canvas.FillRect(ClientRect);
  Pad := FLine div 2;
  for I := 0 to High(FCards) do
  begin
    C := FCards[I];
    Y := C.Top - FBar.Position;
    if (Y + C.Height < 0) or (Y > ClientHeight) then
      Continue;
    if C.Who <> spEditor then
    begin
      Canvas.Brush.Style := bsSolid;
      Canvas.Brush.Color := Inks[FDark, Ord(C.Who)];
      Canvas.Pen.Color := Canvas.Brush.Color;
      Canvas.RoundRect(C.Left, Y, C.Left + C.Width, Y + C.Height, Pad, Pad);
    end;
    Canvas.Brush.Style := bsClear;
    for K := 0 to High(C.Pieces) do
    begin
      Look(C.Pieces[K].Look);
      if C.Who = spEditor then
      begin
        Canvas.Font.Color := Inks[FDark, 4];
        Canvas.TextOut(C.Left + C.Pieces[K].X, Y + C.Pieces[K].Y, C.Pieces[K].Text);
      end
      else
      begin
        Canvas.Font.Color := Inks[FDark, 3];
        Canvas.TextOut(C.Left + Pad + C.Pieces[K].X, Y + Pad + C.Pieces[K].Y,
          C.Pieces[K].Text);
      end;
    end;
  end;
  if Focused then
  begin
    Canvas.Brush.Style := bsClear;
    Canvas.Pen.Color := clHighlight;
    Canvas.Rectangle(0, 0, ClientWidth - FBar.Width, ClientHeight);
  end;
end;

procedure TTalkView.Resize;
begin
  inherited Resize;
  Refresh;
end;

procedure TTalkView.FontChanged(Sender: TObject);
begin
  inherited FontChanged(Sender);
  Refresh;
end;

procedure TTalkView.BarChange(Sender: TObject);
begin
  FAtEnd := FBar.Position >= FHeight - ClientHeight - FLine;
  Invalidate;
end;

procedure TTalkView.MoveBy(ADelta: Integer);
begin
  FBar.Position := EnsureRange(FBar.Position + ADelta, 0, Max(0, FHeight - ClientHeight));
end;

procedure TTalkView.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited KeyDown(Key, Shift);
  case Key of
    VK_UP: MoveBy(-FLine);
    VK_DOWN: MoveBy(FLine);
    VK_PRIOR: MoveBy(-FBar.LargeChange);
    VK_NEXT: MoveBy(FBar.LargeChange);
    VK_HOME: MoveBy(-FHeight);
    VK_END: MoveBy(FHeight);
  else
    Exit;
  end;
  Key := 0;
end;

procedure TTalkView.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if CanFocus then
    SetFocus;
  Invalidate;
end;

function TTalkView.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer;
  MousePos: TPoint): Boolean;
begin
  Result := inherited DoMouseWheel(Shift, WheelDelta, MousePos);
  if Result then
    Exit;
  MoveBy(-WheelDelta * FLine * 3 div 120);
  Result := True;
end;

procedure TTalkView.MenuPopup(Sender: TObject);
var
  P: TPoint;
  I: Integer;
begin
  P := ScreenToClient(Mouse.CursorPos);
  Inc(P.Y, FBar.Position);
  FUnder := -1;
  if FTalk <> nil then
    for I := 0 to Min(High(FCards), FTalk.Count - 1) do
      if (P.Y >= FCards[I].Top) and (P.Y < FCards[I].Top + FCards[I].Height) then
        FUnder := I;
  FCopyOne.Enabled := FUnder >= 0;
end;

procedure TTalkView.CopyOneClick(Sender: TObject);
begin
  if (FTalk <> nil) and (FUnder >= 0) and (FUnder < FTalk.Count) then
    Clipboard.AsText := AdjustLineBreaks(FTalk[FUnder].Words);
end;

procedure TTalkView.CopyAllClick(Sender: TObject);
begin
  if FTalk <> nil then
    Clipboard.AsText := FTalk.Plain;
end;

end.
