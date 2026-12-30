unit udark;

{ Paints the whole program dark, or gives every colour back to the system.

  WHAT THE LCL HAS OF THIS IS NOTHING, on the versions that this editor builds with, so
  each system is asked in its own way:

    Windows has a dark theme for part of its controls -- scroll bars, fields, lists -- and
    none for the rest. The rest is drawn here, over the window procedure of the control:
    buttons, boxes to tick, tabs, the status bar, the menus.
    GTK 2 takes the colours of its widgets from a style, and a new style is enough.
    macOS draws it all: it only has to be told which appearance.

  A PROCEDURE PUT OVER A CONTROL STAYS THERE, and does nothing while the window is light.
  Taking it out in the middle of a message is how a control ends up calling into nowhere.

  WHAT A CONTROL HAD IS KEPT AND GIVEN BACK (TKept), and only what was the system's is
  changed. The editor's own text is not painted here: umainform does it, because its
  colours belong to the highlighter.

  How to ask Windows and GTK comes from FolioUiNative of HtmlViewerLaz (MIT) and from
  OctaFlex Studio, by the same author.

  MIT License. Copyright (c) 2026 Andre Murta. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, Controls, Forms, Dialogs, SynEdit, ulookcolors;

{ The whole program, now, and every window that opens later. }
procedure SetDark(ADark: Boolean);
function DarkNow: Boolean;

{ What was made after its window was shown, such as the text of a new tab. }
procedure Dress(AControl: TControl);
procedure DressEditor(AEdit: TSynEdit);

type
  { The LCL gives a hint the colours of the system, which here are the light ones. }
  TLookHint = class(THintWindow)
  public
    procedure ActivateHint(ARect: TRect; const AWords: String); override;
  end;

{ Over the one of Dialogs: a question of Windows is always light, so a dark program asks in
  a window of its own. A unit that asks names this one after Dialogs. }
function MessageDlg(const ACaption, AWords: String; AType: TMsgDlgType;
  AButtons: TMsgDlgButtons; AHelp: LongInt): TModalResult;

{ How many controls are drawn here, for --selftest. }
function DrawnHere: Integer;

implementation

uses
  {$IFDEF LCLWIN32}Windows, CommCtrl, UxTheme, Win32Extra, WSLCLClasses, WSControls,{$ENDIF}
  {$IFDEF LCLGTK2}ctypes, BaseUnix, Unix, glib2, gtk2, Gtk2Def, Gtk2Proc,{$ENDIF}
  Math, Graphics, Themes, InterfaceBase, StdCtrls, Buttons, ExtCtrls, ComCtrls, Menus, ImgList, LCLType, LCLIntf, LCLProc,
  SynGutterLineNumber;

type
  { The colours of a control before it was dark. It belongs to the control and goes with it. }
  TKept = class(TComponent)
  public
    Color, Ink: TColor;
    OfParent, FontOfParent: Boolean;
  end;

  TOpenControl = class(TControl);
  TOpenEdit = class(TCustomEdit);

  TPainter = class
  public
    procedure Shown(Sender: TObject; AForm: TCustomForm);
    {$IFDEF LCLWIN32}
    procedure DrawMenu(Sender: TObject; ACanvas: TCanvas; ARect: TRect; AState: TOwnerDrawState);
    procedure DrawTool(Sender: TToolButton; AState: Integer);
    procedure DrawSplitter(Sender: TObject);
    procedure DrawRow(AControl: TWinControl; AIndex: Integer; ARect: TRect; AState: TOwnerDrawState);
    {$ENDIF}
  end;

var
  Dark: Boolean = False;
  {$IFNDEF DARWIN}
  C: TLookColors;
  {$ENDIF}
  Painter: TPainter = nil;
  Drawn: Integer = 0;

function DarkNow: Boolean;
begin
  Result := Dark;
end;

function DrawnHere: Integer;
begin
  Result := Drawn;
end;

{$IFNDEF DARWIN}
{ ---- the colours of each control ---- }

function KeptOf(AControl: TControl): TKept;
var
  I: Integer;
begin
  for I := 0 to AControl.ComponentCount - 1 do
    if AControl.Components[I] is TKept then
      Exit(TKept(AControl.Components[I]));
  Result := nil;
end;

function OfSystem(AColor: TColor): Boolean;
begin
  Result := (AColor = clDefault) or (AColor = clNone) or IsSysColor(AColor);
end;

procedure GiveColors(AControl: TControl; ABack, AInk: TColor; AOwnBack: Boolean);
var
  T: TOpenControl;
  K: TKept;
begin
  T := TOpenControl(AControl);
  K := KeptOf(AControl);
  if not Dark then
  begin
    if K = nil then
      Exit;
    T.Color := K.Color;
    T.ParentColor := K.OfParent;
    T.Font.Color := K.Ink;
    T.ParentFont := K.FontOfParent;
    {$IFDEF LCLGTK2}
    { For this one the LCL takes 'the default' as the white of a text once it had a colour. }
    if (AControl is TToolBar) and OfSystem(T.Color) then
      T.Color := clBtnFace;
    {$ENDIF}
    K.Free;
    Exit;
  end;
  if K = nil then
  begin
    K := TKept.Create(AControl);
    K.Color := T.Color;
    K.Ink := T.Font.Color;
    K.OfParent := T.ParentColor;
    K.FontOfParent := T.ParentFont;
  end;
  if OfSystem(K.Color) and (AOwnBack or not K.OfParent) then
    T.Color := ABack;
  if OfSystem(K.Ink) and (AOwnBack or not K.FontOfParent) then
    T.Font.Color := AInk;
end;

procedure ColorsOf(AControl: TControl);
begin
  if AControl is TCustomSynEdit then
    Exit;
  {$IFDEF LCLGTK2}
  { The style of GTK does the rest. These have a window painted by the LCL, with the colour
    that the system had when the window was made. }
  if not ((AControl is TCustomForm) or (AControl is TCustomPage) or (AControl is TCustomPanel) or
     (AControl is TCustomTabControl) or (AControl is TToolBar) or (AControl is TScrollBox)) then
    Exit;
  {$ENDIF}
  if (AControl is TCustomMemo) or (AControl is TCustomListBox) or
     (AControl is TCustomListView) then
    GiveColors(AControl, C.Paper, C.Ink, True)
  else if (AControl is TCustomEdit) or (AControl is TCustomComboBox) then
    GiveColors(AControl, C.Field, C.Ink, True)
  else if (AControl is TCustomForm) or (AControl is TCustomPage) or
     (AControl is TCustomTabControl) or (AControl is TToolBar) or
     (AControl is TStatusBar) then
    GiveColors(AControl, C.Face, C.FaceInk, True)
  else
    GiveColors(AControl, C.Face, C.FaceInk, False);
end;
{$ENDIF}

{$IFDEF LCLWIN32}
{ ======================================================================== Windows ======= }

const
  { What was there before us, and whether the mouse is over it. Properties of the window,
    because a control may lose its window and get another. }
  OLD: PWideChar = 'PhosphorIDE.old';
  HOT: PWideChar = 'PhosphorIDE.hot';
  { That what an empty field says of itself is on the screen. }
  SAID: PWideChar = 'PhosphorIDE.said';
  { Of vsstyle.h. }
  PART_RADIO = 2;
  PART_CHECK = 3;

type
  TSetMode = function(AMode: Integer): Integer; stdcall;
  TAllowWindow = function(AWnd: HWND; AAllow: BOOL): BOOL; stdcall;
  TPlain = procedure; stdcall;
  TDwmSet = function(AWnd: HWND; AWhat: DWORD; AValue: Pointer; ASize: DWORD): HRESULT; stdcall;
  TVersion = record
    Size, Major, Minor, Build, Platform_: DWORD;
    Words: array[0..127] of WideChar;
  end;
  TGetVersion = function(var AVersion: TVersion): LongInt; stdcall;

var
  Build: DWORD = 0;
  SetMode: TSetMode = nil;
  AllowWindow: TAllowWindow = nil;
  Refresh, FlushMenus: TPlain;
  DwmSet: TDwmSet = nil;
  MenuBrush: HBRUSH = 0;

{ By ordinal, because Windows gives them no name; Explorer uses the same ones. Each is
  looked for only on the versions that have it: before 18362 the 135 was another function. }
procedure FindApis;
var
  H: HMODULE;
  Get: TGetVersion;
  V: TVersion;
begin
  if Build <> 0 then
    Exit;
  Build := 1;
  V := Default(TVersion);
  V.Size := SizeOf(V);
  Pointer(Get) := GetProcAddress(GetModuleHandle('ntdll.dll'), 'RtlGetVersion');
  if Assigned(Get) and (Get(V) = 0) then
    Build := V.Build;
  if Build < 18362 then
    Exit;
  H := LoadLibrary('uxtheme.dll');
  if H <> 0 then
  begin
    Pointer(Refresh) := GetProcAddress(H, PChar(PtrUInt(104)));
    Pointer(AllowWindow) := GetProcAddress(H, PChar(PtrUInt(133)));
    Pointer(SetMode) := GetProcAddress(H, PChar(PtrUInt(135)));
    Pointer(FlushMenus) := GetProcAddress(H, PChar(PtrUInt(136)));
  end;
  H := LoadLibrary('dwmapi.dll');
  if H <> 0 then
    Pointer(DwmSet) := GetProcAddress(H, 'DwmSetWindowAttribute');
end;

{ ---- drawing ---- }

procedure Fill(DC: HDC; const R: TRect; AColor: TColor);
var
  B: HBRUSH;
begin
  B := CreateSolidBrush(ColorToRGB(AColor));
  Windows.FillRect(DC, R, B);
  Windows.DeleteObject(B);
end;

procedure Frame(DC: HDC; const R: TRect; AColor: TColor);
var
  B: HBRUSH;
begin
  B := CreateSolidBrush(ColorToRGB(AColor));
  Windows.FrameRect(DC, R, B);
  Windows.DeleteObject(B);
end;

procedure Write_(DC: HDC; const AWords: String; R: TRect; AColor: TColor; AHow: UINT);
var
  W: UnicodeString;
begin
  W := UTF8Decode(AWords);
  Windows.SetBkMode(DC, TRANSPARENT);
  Windows.SetTextColor(DC, ColorToRGB(AColor));
  Windows.DrawTextW(DC, PWideChar(W), Length(W), R, AHow);
end;

{ What is behind a control. }
function BehindOf(AControl: TControl): TColor;
begin
  AControl := AControl.Parent;
  while AControl <> nil do
  begin
    if not OfSystem(AControl.Color) then
      Exit(AControl.Color);
    AControl := AControl.Parent;
  end;
  Result := C.Face;
end;

{ The underlines of the keys show as Windows says: after Alt, or always. }
function NoKeys(AWnd: HWND): UINT;
begin
  Result := 0;
  if Windows.SendMessage(AWnd, WM_QUERYUISTATE, 0, 0) and UISF_HIDEACCEL <> 0 then
    Result := DT_HIDEPREFIX;
end;

procedure DrawButton(AWnd: HWND; AButton: TWinControl; DC: HDC; const R: TRect);
var
  Back, Ink, Edge: TColor;
  Says: LRESULT;
  B, P, OldB, OldP: HGDIOBJ;
begin
  Says := Windows.SendMessage(AWnd, BM_GETSTATE, 0, 0);
  Back := C.Button;
  Ink := C.ButtonInk;
  Edge := C.FieldLine;
  if GetPropW(AWnd, HOT) <> 0 then
    Back := C.ButtonHot;
  if GetWindowLong(AWnd, GWL_STYLE) and $0F = BS_DEFPUSHBUTTON then
    Edge := C.Accent;
  if Says and BST_PUSHED <> 0 then
    Back := Mixed(Back, clBlack, 0.25);
  if Says and BST_FOCUS <> 0 then
    Edge := C.Ink;
  if not IsWindowEnabled(AWnd) then
  begin
    Back := Mixed(Back, BehindOf(AButton), 0.6);
    Edge := Back;
    Ink := C.Faded;
  end;
  Fill(DC, R, BehindOf(AButton));
  B := CreateSolidBrush(ColorToRGB(Back));
  P := CreatePen(PS_SOLID, 1, ColorToRGB(Edge));
  OldB := Windows.SelectObject(DC, B);
  OldP := Windows.SelectObject(DC, P);
  Windows.RoundRect(DC, R.Left, R.Top, R.Right, R.Bottom, 6, 6);
  Windows.SelectObject(DC, OldP);
  Windows.SelectObject(DC, OldB);
  Windows.DeleteObject(P);
  Windows.DeleteObject(B);
  Write_(DC, AButton.Caption, R, Ink, DT_CENTER or DT_VCENTER or DT_SINGLELINE or NoKeys(AWnd));
end;

procedure DrawCheck(AWnd: HWND; ABox: TWinControl; DC: HDC; const R: TRect);
var
  Theme: HTHEME;
  Part, State: Integer;
  S: TSize;
  Q: TRect;
  Ink: TColor;
begin
  Fill(DC, R, BehindOf(ABox));
  Part := PART_CHECK;
  if ABox is TRadioButton then
    Part := PART_RADIO;
  State := 1;
  if not IsWindowEnabled(AWnd) then
    State := 4
  else if Windows.SendMessage(AWnd, BM_GETSTATE, 0, 0) and BST_PUSHED <> 0 then
    State := 3
  else if GetPropW(AWnd, HOT) <> 0 then
    State := 2;
  Inc(State, 4 * Windows.SendMessage(AWnd, BM_GETCHECK, 0, 0));
  S.cx := ABox.Scale96ToFont(13);
  S.cy := S.cx;
  Theme := OpenThemeData(AWnd, 'DarkMode_Explorer::Button');
  if Theme <> 0 then
    GetThemePartSize(Theme, DC, Part, State, nil, TS_DRAW, S);
  Q := Types.Bounds(0, (R.Bottom - S.cy) div 2, S.cx, S.cy);
  if Theme <> 0 then
  begin
    DrawThemeBackground(Theme, DC, Part, State, Q, nil);
    CloseThemeData(Theme);
  end
  else
  begin
    Frame(DC, Q, C.Ink);
    if State > 4 then
      Fill(DC, Types.Rect(Q.Left + 3, Q.Top + 3, Q.Right - 3, Q.Bottom - 3), C.Ink);
  end;
  Ink := ABox.Font.Color;
  if OfSystem(Ink) then
    Ink := C.FaceInk;
  if not IsWindowEnabled(AWnd) then
    Ink := C.Faded;
  Q := Types.Rect(Q.Right + ABox.Scale96ToFont(4), 0, R.Right, R.Bottom);
  Write_(DC, ABox.Caption, Q, Ink, DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or NoKeys(AWnd));
  if (GetFocus = AWnd) and
     (Windows.SendMessage(AWnd, WM_QUERYUISTATE, 0, 0) and UISF_HIDEFOCUS = 0) then
  begin
    Dec(Q.Left, 2);
    Frame(DC, Q, C.Accent);
  end;
end;

procedure DrawGroup(AWnd: HWND; AGroup: TWinControl; DC: HDC; const R: TRect);
var
  Q: TRect;
  S: TSize;
  W: UnicodeString;
begin
  Fill(DC, R, BehindOf(AGroup));
  W := UTF8Decode(AGroup.Caption);
  S := Default(TSize);
  Windows.GetTextExtentPoint32W(DC, PWideChar(W), Length(W), S);
  Q := R;
  Q.Top := S.cy div 2;
  Frame(DC, Q, C.Line);
  if W = '' then
    Exit;
  Q := Types.Bounds(8, 0, S.cx + 4, S.cy);
  Fill(DC, Q, BehindOf(AGroup));
  Inc(Q.Left, 2);
  Write_(DC, AGroup.Caption, Q, C.FaceInk, DT_SINGLELINE or NoKeys(AWnd));
end;

procedure DrawTabs(AWnd: HWND; ATabs: TCustomTabControl; DC: HDC; const R: TRect);
var
  I, Now: Integer;
  Q: TRect;
  Item: TTCITEMW;
  Words: array[0..255] of WideChar;
  Ink: TColor;
begin
  Fill(DC, R, BehindOf(ATabs));
  Q := R;
  Windows.SendMessage(AWnd, TCM_ADJUSTRECT, 0, LPARAM(@Q));
  InflateRect(Q, 2, 2);
  Fill(DC, Q, C.Face);
  Frame(DC, Q, C.Line);
  Now := Windows.SendMessage(AWnd, TCM_GETCURSEL, 0, 0);
  for I := 0 to Windows.SendMessage(AWnd, TCM_GETITEMCOUNT, 0, 0) - 1 do
  begin
    if Windows.SendMessage(AWnd, TCM_GETITEMRECT, I, LPARAM(@Q)) = 0 then
      Continue;
    Item := Default(TTCITEMW);
    Words[0] := #0;
    Item.mask := TCIF_TEXT;
    Item.pszText := @Words[0];
    Item.cchTextMax := High(Words);
    Windows.SendMessage(AWnd, TCM_GETITEMW, I, LPARAM(@Item));
    Ink := C.Quiet;
    if I = Now then
    begin
      Ink := C.ChosenInk;
      Fill(DC, Q, C.Paper);
    end;
    Frame(DC, Q, C.Line);
    if I = Now then
    begin
      Fill(DC, Types.Rect(Q.Left, Q.Top, Q.Right, Q.Top + 2), C.Accent);
      { Open to the page under it. }
      Fill(DC, Types.Rect(Q.Left + 1, Q.Bottom - 1, Q.Right - 1, Q.Bottom + 1), C.Paper);
    end;
    Write_(DC, UTF8Encode(UnicodeString(PWideChar(@Words[0]))), Q, Ink,
      DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
  end;
end;

procedure DrawStatus(AWnd: HWND; ABar: TStatusBar; DC: HDC; const R: TRect);
var
  I: Integer;
  Q: TRect;
begin
  Fill(DC, R, C.Face);
  Fill(DC, Types.Rect(0, 0, R.Right, 1), C.Line);
  if ABar.SimplePanel then
  begin
    Q := R;
    Inc(Q.Left, 4);
    Write_(DC, ABar.SimpleText, Q, C.FaceInk, DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
    Exit;
  end;
  for I := 0 to ABar.Panels.Count - 1 do
  begin
    if Windows.SendMessage(AWnd, SB_GETRECT, I, LPARAM(@Q)) = 0 then
      Continue;
    if I > 0 then
      Fill(DC, Types.Rect(Q.Left - 1, Q.Top + 2, Q.Left, Q.Bottom - 2), C.Line);
    Inc(Q.Left, 4);
    Write_(DC, ABar.Panels[I].Text, Q, C.FaceInk,
      DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX or DT_END_ELLIPSIS);
  end;
end;

{ In a bitmap, or it flickers. ANOT_OVER leaves the children to draw themselves. }
procedure DrawWindow(AWnd: HWND; DC: HDC; ANotOver: Boolean);
var
  W: TWinControl;
  R, Q: TRect;
  Memory: HDC;
  Bitmap, WasBitmap, WasFont: HGDIOBJ;
  Child: HWND;
begin
  W := FindControl(AWnd);
  Windows.GetClientRect(AWnd, R);
  if (W = nil) or (R.Right <= 0) or (R.Bottom <= 0) then
    Exit;
  Memory := Windows.CreateCompatibleDC(DC);
  Bitmap := Windows.CreateCompatibleBitmap(DC, R.Right, R.Bottom);
  WasBitmap := Windows.SelectObject(Memory, Bitmap);
  WasFont := Windows.SendMessage(AWnd, WM_GETFONT, 0, 0);
  if WasFont <> 0 then
    WasFont := Windows.SelectObject(Memory, WasFont);
  if W is TCustomTabControl then
    DrawTabs(AWnd, TCustomTabControl(W), Memory, R)
  else if W is TStatusBar then
    DrawStatus(AWnd, TStatusBar(W), Memory, R)
  else if W is TCustomGroupBox then
    DrawGroup(AWnd, W, Memory, R)
  else if W is TCustomButton then
    DrawButton(AWnd, W, Memory, R)
  else
    DrawCheck(AWnd, W, Memory, R);
  if ANotOver then
  begin
    Child := GetWindow(AWnd, GW_CHILD);
    while Child <> 0 do
    begin
      if IsWindowVisible(Child) then
      begin
        Windows.GetWindowRect(Child, Q);
        MapWindowPoints(0, AWnd, Q, 2);
        Windows.ExcludeClipRect(DC, Q.Left, Q.Top, Q.Right, Q.Bottom);
      end;
      Child := GetWindow(Child, GW_HWNDNEXT);
    end;
  end;
  Windows.BitBlt(DC, 0, 0, R.Right, R.Bottom, Memory, 0, 0, SRCCOPY);
  if WasFont <> 0 then
    Windows.SelectObject(Memory, WasFont);
  Windows.SelectObject(Memory, WasBitmap);
  Windows.DeleteObject(Bitmap);
  Windows.DeleteDC(Memory);
end;

{ ---- over the window procedures ---- }

function CallOld(AWnd: HWND; AMsg: UINT; W: WPARAM; L: LPARAM): LRESULT;
var
  P: HANDLE;
begin
  P := GetPropW(AWnd, OLD);
  if P = 0 then
    Exit(DefWindowProcW(AWnd, AMsg, W, L));
  if AMsg = WM_NCDESTROY then
  begin
    SetWindowLongPtrW(AWnd, GWLP_WNDPROC, LONG_PTR(P));
    RemovePropW(AWnd, OLD);
    RemovePropW(AWnd, HOT);
    RemovePropW(AWnd, SAID);
  end;
  Result := CallWindowProcW(WNDPROC(P), AWnd, AMsg, W, L);
end;

{ A control that is drawn here from end to end. }
function DrawnProc(AWnd: HWND; AMsg: UINT; W: WPARAM; L: LPARAM): LRESULT; stdcall;
var
  P: Windows.TPaintStruct;
  R: TRect;
  E: Windows.TTrackMouseEvent;
begin
  if Dark then
    case AMsg of
      WM_PAINT:
        begin
          DrawWindow(AWnd, Windows.BeginPaint(AWnd, P), True);
          Windows.EndPaint(AWnd, P);
          Exit(0);
        end;
      WM_PRINTCLIENT:
        begin
          DrawWindow(AWnd, HDC(W), False);
          Exit(0);
        end;
      WM_ERASEBKGND:
        begin
          { THE LCL COUNTS THESE, and one that it does not see makes it skip the next one,
            of another window, which then stays light. So it sees it, and what it drew is
            covered. A page asks for this too, for what is behind it. }
          CallOld(AWnd, AMsg, W, L);
          Windows.GetClientRect(AWnd, R);
          Fill(HDC(W), R, C.Face);
          Exit(1);
        end;
    end;
  Result := CallOld(AWnd, AMsg, W, L);
  if not Dark then
    Exit;
  case AMsg of
    WM_MOUSEMOVE:
      if GetPropW(AWnd, HOT) = 0 then
      begin
        SetPropW(AWnd, HOT, 1);
        E := Default(Windows.TTrackMouseEvent);
        E.cbSize := SizeOf(E);
        E.dwFlags := TME_LEAVE;
        E.hwndTrack := AWnd;
        Windows.TrackMouseEvent(@E);
        Windows.InvalidateRect(AWnd, nil, False);
      end;
    WM_MOUSELEAVE:
      begin
        RemovePropW(AWnd, HOT);
        Windows.InvalidateRect(AWnd, nil, False);
      end;
    { The control draws part of these on the spot, in its own light way. }
    WM_ENABLE, WM_SETFOCUS, WM_KILLFOCUS, WM_SETTEXT, WM_UPDATEUISTATE, WM_SIZE, BM_SETSTATE,
    BM_SETCHECK, BM_SETSTYLE, TCM_SETCURSEL, TCM_INSERTITEMW, TCM_DELETEITEM, TCM_SETITEMW,
    SB_SETTEXTW, SB_SETPARTS, WM_LBUTTONDOWN, WM_LBUTTONUP:
      Windows.InvalidateRect(AWnd, nil, False);
  end;
end;

{ The edge of a list or a text, and the corner between its bars, which Windows draws light. }
procedure DrawEdge_(AWnd: HWND);
var
  W: TWinControl;
  DC: HDC;
  R, Q: TRect;
  Wide, I: Integer;
  Style: LONG_PTR;
begin
  W := FindControl(AWnd);
  if W = nil then
    Exit;
  Windows.GetWindowRect(AWnd, R);
  Windows.GetClientRect(AWnd, Q);
  MapWindowPoints(AWnd, 0, Q, 2);
  Types.OffsetRect(Q, -R.Left, -R.Top);
  Types.OffsetRect(R, -R.Left, -R.Top);
  DC := Windows.GetWindowDC(AWnd);
  if DC = 0 then
    Exit;
  Style := GetWindowLongPtrW(AWnd, GWL_STYLE);
  if Style and (WS_VSCROLL or WS_HSCROLL) = WS_VSCROLL or WS_HSCROLL then
    Fill(DC, Types.Rect(Q.Right, Q.Bottom, R.Right, R.Bottom), C.Face);
  Wide := 0;
  if GetWindowLongPtrW(AWnd, GWL_EXSTYLE) and WS_EX_CLIENTEDGE <> 0 then
    Wide := GetSystemMetrics(SM_CXEDGE)
  else if Style and WS_BORDER <> 0 then
    Wide := 1;
  for I := 1 to Wide do
  begin
    if I = 1 then
      Frame(DC, R, C.Line)
    else
      Frame(DC, R, W.Color);
    InflateRect(R, -1, -1);
  end;
  Windows.ReleaseDC(AWnd, DC);
end;

{ What an empty field says of itself. In the grey of Windows it cannot be read on the dark.
  The LCL writes it as if it were the text, or Windows shows it where there is none. }
function SaysHint(AWnd: HWND): Boolean;
var
  E: TOpenEdit;
begin
  E := TOpenEdit(FindControl(AWnd));
  Result := (E <> nil) and (TControl(E) is TCustomEdit) and (E.TextHint <> '') and
    ((E.EmulatedTextHintStatus = thsShowing) or ((GetWindowTextLengthW(AWnd) = 0) and
     (WidgetSet.GetLCLCapability(lcTextHint) = LCL_CAPABILITY_YES)));
end;

{ After a key Windows draws only the line that it changed, at once and with no WM_PAINT. So
  the whole field is drawn again when the hint comes, stays or goes. }
procedure FollowHint(AWnd: HWND; AMsg: UINT);
begin
  case AMsg of
    WM_CHAR, WM_KEYDOWN, WM_SETTEXT, WM_PASTE, WM_CUT, WM_CLEAR, WM_UNDO, EM_UNDO,
    EM_REPLACESEL, WM_SETFOCUS, WM_KILLFOCUS, WM_IME_COMPOSITION, WM_IME_ENDCOMPOSITION:
      if SaysHint(AWnd) or (GetPropW(AWnd, SAID) <> 0) then
        Windows.InvalidateRect(AWnd, nil, True);
  end;
end;

procedure DrawHint_(AWnd: HWND; AMsg: UINT; AOn: HDC);
var
  E: TOpenEdit;
  R: TRect;
  DC: HDC;
  WasFont: HGDIOBJ;
begin
  if not SaysHint(AWnd) then
  begin
    RemovePropW(AWnd, SAID);
    Exit;
  end;
  SetPropW(AWnd, SAID, 1);
  E := TOpenEdit(FindControl(AWnd));
  R := Default(TRect);
  Windows.SendMessage(AWnd, EM_GETRECT, 0, LPARAM(@R));
  DC := AOn;
  if AMsg = WM_PAINT then
    DC := Windows.GetDC(AWnd);
  WasFont := Windows.SelectObject(DC, Windows.SendMessage(AWnd, WM_GETFONT, 0, 0));
  Fill(DC, R, E.Color);
  Inc(R.Left, LoWord(DWORD(Windows.SendMessage(AWnd, EM_GETMARGINS, 0, 0))));
  Write_(DC, E.TextHint, R, C.Quiet, DT_NOPREFIX or DT_WORDBREAK or DT_EDITCONTROL);
  Windows.SelectObject(DC, WasFont);
  if AMsg = WM_PAINT then
    Windows.ReleaseDC(AWnd, DC);
end;

function EdgeProc(AWnd: HWND; AMsg: UINT; W: WPARAM; L: LPARAM): LRESULT; stdcall;
var
  N: PNMCustomDraw;
begin
  { The names of the columns, which come through the list: without this they are black. }
  if Dark and (AMsg = WM_NOTIFY) and (PNMHdr(L)^.code = NM_CUSTOMDRAW) and
     (PNMHdr(L)^.hwndFrom = HWND(Windows.SendMessage(AWnd, LVM_GETHEADER, 0, 0))) then
  begin
    N := PNMCustomDraw(L);
    if N^.dwDrawStage = CDDS_PREPAINT then
      Exit(CDRF_NOTIFYITEMDRAW);
    if N^.dwDrawStage = CDDS_ITEMPREPAINT then
      Windows.SetTextColor(N^.hdc, ColorToRGB(C.FaceInk));
    Exit(CDRF_DODEFAULT);
  end;
  Result := CallOld(AWnd, AMsg, W, L);
  if Dark and (AMsg = WM_NCPAINT) then
    DrawEdge_(AWnd);
  if Dark then
    FollowHint(AWnd, AMsg);
  if Dark and ((AMsg = WM_PAINT) or (AMsg = WM_PRINTCLIENT)) then
    DrawHint_(AWnd, AMsg, HDC(W));
end;

function FieldProc(AWnd: HWND; AMsg: UINT; W: WPARAM; L: LPARAM): LRESULT; stdcall;
begin
  Result := CallOld(AWnd, AMsg, W, L);
  if Dark then
    FollowHint(AWnd, AMsg);
  if Dark and ((AMsg = WM_PAINT) or (AMsg = WM_PRINTCLIENT)) then
    DrawHint_(AWnd, AMsg, HDC(W));
end;

{ A menu that is about to open. }
function MenuProc(AWnd: HWND; AMsg: UINT; W: WPARAM; L: LPARAM): LRESULT; stdcall;
var
  Info: TMenuInfo;
begin
  Result := CallOld(AWnd, AMsg, W, L);
  if not Dark or (AMsg <> WM_INITMENUPOPUP) or (HiWord(DWORD(L)) <> 0) then
    Exit;
  Info := Default(TMenuInfo);
  Info.cbSize := SizeOf(Info);
  Info.fMask := MIM_BACKGROUND;
  Info.hbrBack := MenuBrush;
  SetMenuInfo(HMENU(W), @Info);
end;

{ Under the menu bar Windows leaves a light line, and no message to change it. }
function FormProc(AWnd: HWND; AMsg: UINT; W: WPARAM; L: LPARAM): LRESULT; stdcall;
var
  R, Q: TRect;
  DC: HDC;
begin
  Result := CallOld(AWnd, AMsg, W, L);
  if not Dark or (GetMenu(AWnd) = 0) or not ((AMsg = WM_NCPAINT) or (AMsg = WM_NCACTIVATE)) then
    Exit;
  Windows.GetWindowRect(AWnd, R);
  Windows.GetClientRect(AWnd, Q);
  MapWindowPoints(AWnd, 0, Q, 2);
  Types.OffsetRect(Q, -R.Left, -R.Top);
  DC := Windows.GetWindowDC(AWnd);
  if DC = 0 then
    Exit;
  Fill(DC, Types.Rect(Q.Left, Q.Top - 1, Q.Right, Q.Top), C.Line);
  Windows.ReleaseDC(AWnd, DC);
end;

procedure PutOver(AWnd: HWND; AProc: WNDPROC);
begin
  if GetPropW(AWnd, OLD) <> 0 then
    Exit;
  SetPropW(AWnd, OLD, HANDLE(SetWindowLongPtrW(AWnd, GWLP_WNDPROC, LONG_PTR(AProc))));
  if AProc = @DrawnProc then
    Inc(Drawn);
end;

{ The theme of Windows for one window. '' is the usual one. }
procedure Themed(AWnd: HWND; const AName: UnicodeString);
begin
  if AWnd = 0 then
    Exit;
  if Assigned(AllowWindow) then
    AllowWindow(AWnd, Dark);
  if Dark then
    SetWindowTheme(AWnd, PWideChar(AName), nil)
  else
    SetWindowTheme(AWnd, nil, nil);
  Windows.SetWindowPos(AWnd, 0, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or SWP_NOZORDER or
    SWP_NOACTIVATE or SWP_FRAMECHANGED);
end;

{ The arrows of a number, or of tabs that do not fit, are a window beside or inside. }
function EachArrows(AWnd: HWND; {%H-}L: LPARAM): BOOL; stdcall;
var
  Name: array[0..31] of WideChar;
begin
  Name[0] := #0;
  GetClassNameW(AWnd, @Name[0], Length(Name));
  if WideCompareText(UnicodeString(PWideChar(@Name[0])), 'msctls_updown32') = 0 then
    Themed(AWnd, 'DarkMode_Explorer');
  Result := True;
end;

{ The menus that belong to a window or to a control in it. }
procedure DressMenus(AOwner: TComponent);
var
  I: Integer;
  M: TMenu;
  Info: TMenuInfo;
begin
  for I := 0 to AOwner.ComponentCount - 1 do
    if AOwner.Components[I] is TMenu then
    begin
      M := TMenu(AOwner.Components[I]);
      M.OnDrawItem := nil;
      if Dark then
        M.OnDrawItem := @Painter.DrawMenu;
      { Where no item is: the rest of the bar, and the edges of what opens. }
      Info := Default(TMenuInfo);
      Info.cbSize := SizeOf(Info);
      Info.fMask := MIM_BACKGROUND or MIM_APPLYTOSUBMENUS;
      if Dark then
        Info.hbrBack := MenuBrush;
      { One that opens at a click gets another handle each time; MenuProc sees to it. }
      if M.HandleAllocated then
        SetMenuInfo(M.Handle, @Info);
    end;
end;

procedure DressForm(AForm: TCustomForm);
var
  Owner: HWND;
  Yes: BOOL;
  What: DWORD;
begin
  if Assigned(AllowWindow) then
    AllowWindow(AForm.Handle, Dark);
  if Assigned(DwmSet) then
  begin
    Yes := Dark;
    What := 20;                      { DWMWA_USE_IMMERSIVE_DARK_MODE }
    if Build < 18985 then
      What := 19;
    DwmSet(AForm.Handle, What, @Yes, SizeOf(Yes));
  end;
  PutOver(AForm.Handle, @FormProc);
  { The hidden window of the program, which owns the first form: the LCL opens the menus of a
    right click from there. }
  Owner := GetWindow(AForm.Handle, GW_OWNER);
  if (Owner <> 0) and (FindControl(Owner) = nil) then
    PutOver(Owner, @MenuProc);
  Windows.SetWindowPos(AForm.Handle, 0, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or
    SWP_NOZORDER or SWP_NOACTIVATE or SWP_FRAMECHANGED);
  if GetMenu(AForm.Handle) <> 0 then
    DrawMenuBar(AForm.Handle);
end;

procedure DressWindow(W: TWinControl);
var
  Combo: TComboBoxInfo;
  Rows: TListBox;
begin
  { Windows 11 paints the chosen line of a dark list white under its white words, with any
    theme. This gives the list another window, so it comes before what is put over it. }
  if W is TListBox then
  begin
    Rows := TListBox(W);
    if Dark and (Rows.Style = lbStandard) then
    begin
      Rows.OnDrawItem := @Painter.DrawRow;
      Rows.Style := lbOwnerDrawFixed;
    end
    else if not Dark and (Rows.OnDrawItem = @Painter.DrawRow) then
    begin
      Rows.Style := lbStandard;
      Rows.OnDrawItem := nil;
    end;
  end;
  DressMenus(W);
  if W is TCustomForm then
    DressForm(TCustomForm(W))
  else if (W is TCustomButton) or (W is TCustomCheckBox) or (W is TRadioButton) or
     (W is TStatusBar) or (W is TCustomGroupBox) then
  begin
    PutOver(W.Handle, @DrawnProc);
    { The LCL draws the words of this one in a picture and leaves the window without any,
      and a screen reader reads the window. }
    if Dark and (W is TCustomBitBtn) then
      Windows.SetWindowTextW(W.Handle, PWideChar(UTF8Decode(W.Caption)));
  end
  else if W is TCustomTabControl then
  begin
    PutOver(W.Handle, @DrawnProc);
    EnumChildWindows(W.Handle, @EachArrows, 0);
  end
  else if W is TCustomComboBox then
  begin
    Themed(W.Handle, 'DarkMode_CFD');
    Combo := Default(TComboBoxInfo);
    Combo.cbSize := SizeOf(Combo);
    if GetComboBoxInfo(W.Handle, @Combo) then
      Themed(Combo.hwndList, 'DarkMode_Explorer');
  end
  else if (W is TCustomEdit) and not (W is TCustomMemo) then
  begin
    PutOver(W.Handle, @FieldProc);
    Themed(W.Handle, 'DarkMode_CFD');
    EnumChildWindows(Windows.GetParent(W.Handle), @EachArrows, 0);
  end
  else if (W is TCustomMemo) or (W is TCustomListBox) or (W is TCustomListView) or
     (W is TCustomSynEdit) or (W is TCustomScrollBar) or (W is TScrollingWinControl) then
  begin
    PutOver(W.Handle, @EdgeProc);
    Themed(W.Handle, 'DarkMode_Explorer');
    if W is TCustomListView then
    begin
      Themed(HWND(Windows.SendMessage(W.Handle, LVM_GETHEADER, 0, 0)), 'DarkMode_ItemsView');
      { It keeps the colours that it was given, and the LCL gives them again only when
        they are other names. }
      TWSWinControlClass(W.WidgetSetClass).SetColor(W);
      TWSWinControlClass(W.WidgetSetClass).SetFont(W, W.Font);
    end;
  end
  else if W is TToolBar then
  begin
    TToolBar(W).OnPaintButton := nil;
    if Dark then
      TToolBar(W).OnPaintButton := @Painter.DrawTool;
  end
  else if W is TSplitter then
  begin
    TSplitter(W).OnPaint := nil;
    if Dark then
      TSplitter(W).OnPaint := @Painter.DrawSplitter;
  end;
end;

{ ---- what the LCL draws, and asks for ---- }

procedure TPainter.DrawMenu(Sender: TObject; ACanvas: TCanvas; ARect: TRect;
  AState: TOwnerDrawState);
var
  M: TMenuItem;
  Ink: TColor;
  R: TRect;
  Style: TTextStyle;
  X, Y, U: Integer;
  Key: Word;
  Shift: TShiftState;
begin
  M := TMenuItem(Sender);
  U := MulDiv(8, Screen.PixelsPerInch, 96);
  ACanvas.Brush.Style := bsSolid;
  ACanvas.Brush.Color := C.Menu;
  if M.IsInMenuBar then
    ACanvas.Brush.Color := C.Face;
  Ink := C.FaceInk;
  if not M.Enabled then
    Ink := C.Faded
  else if ([odSelected, odHotLight] * AState <> []) and not M.IsLine then
  begin
    ACanvas.Brush.Color := C.Chosen;
    Ink := C.ChosenInk;
  end;
  ACanvas.FillRect(ARect);
  if M.IsLine then
  begin
    ACanvas.Pen.Color := C.MenuLine;
    Y := (ARect.Top + ARect.Bottom) div 2;
    ACanvas.Line(ARect.Left + U, Y, ARect.Right - U, Y);
  end
  else
  begin
    ACanvas.Font.Assign(Screen.MenuFont);
    ACanvas.Font.Color := Ink;
    Style := ACanvas.TextStyle;
    Style.Layout := tlCenter;
    Style.SingleLine := True;
    Style.Opaque := False;
    Style.ShowPrefix := True;
    R := ARect;
    if M.IsInMenuBar then
      Style.Alignment := taCenter
    else
      Inc(R.Left, 4 * U);
    Dec(R.Right, 2 * U * Ord(not M.IsInMenuBar));
    ACanvas.TextRect(R, R.Left, R.Top, M.Caption, Style);
    if M.ShortCut <> 0 then
    begin
      Style.Alignment := taRightJustify;
      Style.ShowPrefix := False;
      if M.Enabled and not (odSelected in AState) then
        ACanvas.Font.Color := C.Quiet;
      ShortCutToKey(M.ShortCut, Key, Shift);
      ACanvas.TextRect(R, R.Left, R.Top, KeyAndShiftStateToKeyString(Key, Shift), Style);
    end;
    ACanvas.Pen.Color := Ink;
    ACanvas.Pen.Width := Max(1, U div 5);
    X := ARect.Left + 2 * U;
    Y := (ARect.Top + ARect.Bottom) div 2;
    if M.Checked and M.RadioItem then
    begin
      ACanvas.Brush.Color := Ink;
      ACanvas.Ellipse(X - U div 3, Y - U div 3, X + U div 3 + 1, Y + U div 3 + 1);
    end
    else if M.Checked then
      ACanvas.Polyline([Types.Point(X - U div 2, Y), Types.Point(X - U div 8, Y + U div 2 - 1),
        Types.Point(X + U div 2 + 1, Y - U div 2)]);
    if (M.Count > 0) and not M.IsInMenuBar then
    begin
      X := ARect.Right - U;
      ACanvas.Polyline([Types.Point(X - U div 2, Y - U div 2), Types.Point(X, Y), Types.Point(X - U div 2 - 1,
        Y + U div 2 + 1)]);
    end;
    ACanvas.Pen.Width := 1;
  end;
  { Or Windows draws its own arrow, black, over ours. }
  Windows.ExcludeClipRect(ACanvas.Handle, ARect.Left, ARect.Top, ARect.Right, ARect.Bottom);
end;

procedure TPainter.DrawTool(Sender: TToolButton; AState: Integer);
var
  Bar: TToolBar;
  R: TRect;
  Icon, Words: TSize;
  Gap, X: Integer;
  Images: TScaledImageListResolution;
begin
  Bar := TToolBar(Sender.Parent);
  R := Sender.ClientRect;
  with Sender.Canvas do
  begin
    Brush.Style := bsSolid;
    Brush.Color := C.Face;
    if Sender.Style in [tbsDivider, tbsSeparator] then
    begin
      FillRect(R);
      Brush.Color := C.Line;
      X := R.Width div 2;
      FillRect(X, R.Top + 3, X + 1, R.Bottom - 3);
      Exit;
    end;
    { As the themes count: 2 is under the mouse, 3 is pressed. }
    if Sender.Enabled and (AState in [2, 3]) then
      Brush.Color := C.ButtonHot;
    if Sender.Enabled and (AState = 3) then
      Brush.Color := C.Chosen;
    FillRect(R);
    Font.Assign(Bar.Font);
    Font.Color := C.FaceInk;
    if not Sender.Enabled then
      Font.Color := C.Faded;
    Words := TextExtent(Sender.Caption);
    Gap := Bar.Scale96ToFont(3);
    Icon := Types.Size(0, 0);
    if (Bar.Images <> nil) and (Sender.ImageIndex >= 0) then
    begin
      Images := Bar.Images.ResolutionForPPI[Bar.ImagesWidth, Font.PixelsPerInch,
        Bar.GetCanvasScaleFactor];
      Icon := Types.Size(Images.Width, Images.Height);
      X := (R.Width - Icon.cx - Gap - Words.cx) div 2;
      Images.Draw(Sender.Canvas, X, (R.Height - Icon.cy) div 2, Sender.ImageIndex,
        Sender.Enabled);
    end;
    X := (R.Width - Icon.cx - Gap - Words.cx) div 2 + Icon.cx + Gap;
    Brush.Style := bsClear;
    TextOut(X, (R.Height - Words.cy) div 2, Sender.Caption);
    Brush.Style := bsSolid;
  end;
end;

procedure TPainter.DrawRow(AControl: TWinControl; AIndex: Integer; ARect: TRect;
  AState: TOwnerDrawState);
var
  L: TListBox;
begin
  L := TListBox(AControl);
  L.Canvas.Brush.Color := C.Paper;
  L.Canvas.Font.Color := C.Ink;
  if odSelected in AState then
  begin
    L.Canvas.Brush.Color := C.Chosen;
    L.Canvas.Font.Color := C.ChosenInk;
  end;
  L.Canvas.FillRect(ARect);
  if (AIndex >= 0) and (AIndex < L.Items.Count) then
    L.Canvas.TextRect(ARect, ARect.Left + 2, ARect.Top, L.Items[AIndex]);
end;

procedure TPainter.DrawSplitter(Sender: TObject);
var
  S: TSplitter;
begin
  S := TSplitter(Sender);
  S.Canvas.Brush.Color := C.Face;
  S.Canvas.FillRect(S.ClientRect);
end;

{ ---- the program ---- }

procedure DressProgram;
begin
  FindApis;
  if MenuBrush = 0 then
    MenuBrush := CreateSolidBrush(ColorToRGB(LookColors(True).Face));
  { 2 is always dark and 3 is always light, for the menus and the windows that Windows
    itself opens, such as the one to choose a file. }
  if Assigned(SetMode) then
    SetMode(3 - Ord(Dark));
  if Assigned(Refresh) then
    Refresh();
  if Assigned(FlushMenus) then
    FlushMenus();
  { The LCL keeps the themes that it opened, dark or light as they were then, and draws the
    menus of the light with them. }
  ThemeServices.UpdateThemes;
end;
{$ELSE}
{$IFDEF LCLGTK2}
{ ========================================================================== GTK 2 ======= }

var
  WasGtkDark: Boolean = False;
  DesktopTheme: String = '';
  { The style of the dark, in a file that has no name on the disk. GTK keeps what it was given
    as a string for as long as the program lives, whatever is read again; a file it reads
    again, and an empty one gives the desktop its look back (2026-12-30: light was unreadable). }
  StyleFile: cint = -1;

function memfd_create(AName: PChar; AFlags: cuint): cint; cdecl; external 'c';

procedure GiveStyle(const ARc: String);
begin
  if StyleFile < 0 then
  begin
    StyleFile := memfd_create('phosphoride-style', 1);      { 1: not for the children }
    if StyleFile < 0 then
      Exit;
    gtk_rc_parse(PChar('/proc/self/fd/' + IntToStr(StyleFile)));
  end;
  FpFtruncate(StyleFile, 0);
  if ARc <> '' then
    FpPWrite(StyleFile, PChar(ARc), Length(ARc), 0);
  gtk_rc_reparse_all_for_settings(gtk_settings_get_default, True);
end;

function Hex(AColor: TColor): String;
var
  V: LongInt;
begin
  V := ColorToRGB(AColor);
  Result := Format('"#%.2x%.2x%.2x"', [V and $FF, (V shr 8) and $FF, (V shr 16) and $FF]);
end;

{ A light window in a dark desktop takes the light theme of the same family. It is asked
  for before the style, because a new theme forgets the styles given before it. }
procedure FollowTheme;
var
  Name: Pgchar;
  Wanted: String;
begin
  if DesktopTheme = '' then
  begin
    Name := nil;
    g_object_get(gtk_settings_get_default, 'gtk-theme-name', [@Name, nil]);
    DesktopTheme := StrPas(Name);
    g_free(Name);
  end;
  if DesktopTheme = '' then
    Exit;
  { Given even when it is the same: from then on it is of the program, and a desktop that
    goes dark later does not take a light window with it. }
  Wanted := DesktopTheme;
  if not Dark and SameText(Copy(Wanted, Length(Wanted) - 4, 5), '-dark') then
    SetLength(Wanted, Length(Wanted) - 5);
  gtk_settings_set_string_property(gtk_settings_get_default, 'gtk-theme-name',
    PChar(Wanted), 'phosphoride');
end;

procedure DressProgram;
const
  STATES: array[0..4] of String = ('NORMAL', 'ACTIVE', 'PRELIGHT', 'SELECTED', 'INSENSITIVE');
  CONTROLS: array[0..19] of String = ('GtkWindow', 'GtkButton', 'GtkEntry', 'GtkComboBox',
    'GtkRange', 'GtkFrame', 'GtkNotebook', 'GtkTreeView', 'GtkTextView', 'GtkViewport',
    'GtkScrolledWindow', 'GtkMenuShell', 'GtkMenuItem', 'GtkSpinButton', 'GtkArrow',
    'GtkLayout', 'GtkFixed', 'GtkEventBox', 'GtkStatusbar', 'GtkLabel');
var
  P: TLookColors;
  Rc: String;
  I: Integer;
  S: TLazGtkStyle;

  procedure Row(const AWhat: String; const AColors: array of TColor);
  var
    K: Integer;
  begin
    for K := 0 to High(STATES) do
      Rc := Rc + '  ' + AWhat + '[' + STATES[K] + '] = ' + Hex(AColors[K]) + #10;
  end;

begin
  FollowTheme;
  { A light one that was never dark keeps the look of the desktop, whole. }
  if Dark or WasGtkDark then
  begin
    WasGtkDark := True;
    if Dark then
    begin
      P := LookColors(True);
      Rc := 'style "phosphoride" {'#10;
      Row('bg', [P.Face, P.Paper, P.ButtonHot, P.Accent, P.Face]);
      Row('fg', [P.FaceInk, P.FaceInk, P.ChosenInk, P.ChosenInk, P.Faded]);
      Row('base', [P.Paper, P.Chosen, P.Paper, P.Chosen, P.Face]);
      Row('text', [P.Ink, P.ChosenInk, P.Ink, P.ChosenInk, P.Faded]);
      { Without the engine of the theme, which paints with its own colours. }
      Rc := Rc + '  engine "" { }'#10'}'#10;
      for I := 0 to High(CONTROLS) do
        Rc := Rc + 'class "' + CONTROLS[I] + '" style "phosphoride"'#10;
      { The words of a control are a widget of their own. }
      Rc := Rc + 'widget_class "*" style "phosphoride"'#10;
      { In a bar, NORMAL is the part that moves and ACTIVE is where it runs. }
      Rc := Rc + 'style "phosphoride-bar" = "phosphoride" {'#10;
      Row('bg', [P.FieldLine, P.Face, P.Faded, P.FieldLine, P.Face]);
      Rc := Rc + '}'#10'widget_class "*<GtkScrollbar>" style "phosphoride-bar"'#10;
      Rc := Rc + 'style "phosphoride-button" = "phosphoride" {'#10;
      Row('bg', [P.Button, P.Paper, P.ButtonHot, P.Accent, P.Face]);
      Rc := Rc + '}'#10'widget_class "*<GtkButton>" style "phosphoride-button"'#10;
      GiveStyle(Rc);
    end
    else
      GiveStyle('');
    gtk_rc_reset_styles(gtk_settings_get_default);
  end;
  { The LCL read the colours of the system, such as clWindowText, when it started. }
  ReleaseAllStyles;
  for S in [lgsButton, lgsWindow, lgsMenuBar, lgsMenuitem, lgsVerticalScrollbar,
      lgsHorizontalScrollbar, lgsTooltip, lgsComboBox] do
    UpdateSysColorMap(GetStyleWidget(S), S);
  { That renews the numbers. The brushes were made once, with the colours of the desktop at the
    start, and it is with them that a toolbar is painted. }
  for I := 0 to MAX_SYS_COLORS do
    if GetSysColorBrush(I) <> 0 then
      SetGDIColorRef({%H-}PGDIObject(GetSysColorBrush(I))^.GDIBrushColor, GetSysColor(I));
end;
{$ELSE}
{$IFDEF DARWIN}
{ ========================================================================== macOS ======= }

type
  { Each with the exact list of its arguments; ulookcolors says why. }
  TSend0 = function(Obj, Op: Pointer): Pointer; cdecl;
  TSend1 = function(Obj, Op, A: Pointer): Pointer; cdecl;

function ClassOf(Name: PAnsiChar): Pointer; cdecl; external 'objc' name 'objc_getClass';
function OpOf(Name: PAnsiChar): Pointer; cdecl; external 'objc' name 'sel_registerName';
procedure Send; cdecl; external 'objc' name 'objc_msgSend';

procedure DressProgram;
const
  NAMES: array[Boolean] of PAnsiChar = ('NSAppearanceNameAqua', 'NSAppearanceNameDarkAqua');
var
  P: Pointer;
begin
  P := TSend1(@Send)(ClassOf('NSString'), OpOf('stringWithUTF8String:'), NAMES[Dark]);
  P := TSend1(@Send)(ClassOf('NSAppearance'), OpOf('appearanceNamed:'), P);
  if P = nil then
    Exit;
  TSend1(@Send)(TSend0(@Send)(ClassOf('NSApplication'), OpOf('sharedApplication')),
    OpOf('setAppearance:'), P);
  { The LCL reads the colours of the system by this one, which would change only later. }
  TSend1(@Send)(ClassOf('NSAppearance'), OpOf('setCurrentAppearance:'), P);
end;
{$ELSE}
procedure DressProgram;
begin
end;
{$ENDIF}
{$ENDIF}
{$ENDIF}

{ ============================================================================ all ======= }

procedure Dress(AControl: TControl);
{$IFDEF LCLWIN32}
var
  I: Integer;
begin
  if (AControl = nil) or (csDestroying in AControl.ComponentState) or
     (not Dark and (Drawn = 0)) then
    Exit;
  ColorsOf(AControl);
  if not (AControl is TWinControl) then
    Exit;
  TWinControl(AControl).HandleNeeded;
  DressWindow(TWinControl(AControl));
  for I := 0 to TWinControl(AControl).ControlCount - 1 do
    Dress(TWinControl(AControl).Controls[I]);
end;
{$ELSE}
{$IFNDEF DARWIN}
var
  I: Integer;
begin
  if (AControl = nil) or (csDestroying in AControl.ComponentState) then
    Exit;
  ColorsOf(AControl);
  AControl.Invalidate;
  if AControl is TWinControl then
    for I := 0 to TWinControl(AControl).ControlCount - 1 do
      Dress(TWinControl(AControl).Controls[I]);
end;
{$ELSE}
begin
  if (AControl <> nil) and not (csDestroying in AControl.ComponentState) then
    AControl.Invalidate;
end;
{$ENDIF}
{$ENDIF}

procedure DressEditor(AEdit: TSynEdit);
var
  L: TLookColors;
  I: Integer;
begin
  L := LookColors(Dark);
  AEdit.Color := L.Paper;
  AEdit.Font.Color := L.Ink;
  AEdit.RightEdgeColor := L.Edge;
  AEdit.SelectedColor.Background := L.Selection;
  { One colour for all of it: on this blue those of the language cannot be read. }
  AEdit.SelectedColor.Foreground := L.ChosenInk;
  AEdit.Gutter.Color := L.Face;
  { The part of the marks has a colour of its own, and so may one of a later SynEdit. }
  for I := 0 to AEdit.Gutter.Parts.Count - 1 do
    if AEdit.Gutter.Parts[I].MarkupInfo.Background <> clNone then
      AEdit.Gutter.Parts[I].MarkupInfo.Background := L.Face;
  AEdit.Gutter.LineNumberPart(0).MarkupInfo.Foreground := L.LineNumber;
  AEdit.Gutter.SeparatorPart(0).MarkupInfo.Background := L.Paper;
  AEdit.Gutter.SeparatorPart(0).MarkupInfo.Foreground := L.Line;
  AEdit.Gutter.CodeFoldPart(0).MarkupInfo.Foreground := L.Quiet;
end;

procedure TLookHint.ActivateHint(ARect: TRect; const AWords: String);
begin
  Color := clInfoBk;
  Font.Color := clInfoText;
  if Dark then
  begin
    Color := LookColors(True).Field;
    Font.Color := LookColors(True).Ink;
  end;
  inherited ActivateHint(ARect, AWords);
end;

procedure TPainter.Shown(Sender: TObject; AForm: TCustomForm);
begin
  if AForm.Visible and not (AForm is THintWindow) then
    Dress(AForm);
end;

procedure SetDark(ADark: Boolean);
var
  I: Integer;
begin
  if Painter = nil then
  begin
    Painter := TPainter.Create;
    Screen.AddHandlerFormVisibleChanged(@Painter.Shown);
    HintWindowClass := TLookHint;
  end;
  Dark := ADark;
  {$IFNDEF DARWIN}
  C := LookColors(ADark);
  {$ENDIF}
  DressProgram;
  for I := 0 to Screen.CustomFormCount - 1 do
    if Screen.CustomForms[I].HandleAllocated and
       not (Screen.CustomForms[I] is THintWindow) then
    begin
      Dress(Screen.CustomForms[I]);
      {$IFDEF LCLWIN32}
      Windows.RedrawWindow(Screen.CustomForms[I].Handle, nil, 0, RDW_INVALIDATE or RDW_ERASE or
        RDW_FRAME or RDW_ALLCHILDREN);
      {$ENDIF}
    end;
end;

function MessageDlg(const ACaption, AWords: String; AType: TMsgDlgType;
  AButtons: TMsgDlgButtons; AHelp: LongInt): TModalResult;
{$IFDEF LCLWIN32}
var
  F: TForm;
begin
  if not Dark then
    Exit(Dialogs.MessageDlg(ACaption, AWords, AType, AButtons, AHelp));
  F := CreateMessageDialog(ACaption, AWords, AType, AButtons);
  try
    F.Position := poScreenCenter;
    if (Screen.ActiveCustomForm <> nil) then
      F.Position := poOwnerFormCenter;
    Result := F.ShowModal;
  finally
    F.Free;
  end;
end;
{$ELSE}
begin
  Result := Dialogs.MessageDlg(ACaption, AWords, AType, AButtons, AHelp);
end;
{$ENDIF}

finalization
  if Painter <> nil then
    Screen.RemoveHandlerFormVisibleChanged(@Painter.Shown);
  Painter.Free;
  {$IFDEF LCLWIN32}
  if MenuBrush <> 0 then
    DeleteObject(MenuBrush);
  {$ENDIF}
end.
