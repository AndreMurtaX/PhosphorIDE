unit ulookcolors;

{ Light or dark: what the person chose, what the desktop prefers, and the colours.

  No window and no control here, so phosphoridetest pins all of it. Who paints the
  controls is udark.

  THE LIGHT ONE IS THE SYSTEM'S, and has no colours of ours but the few of the text. Until
  2026-12-30 dark was a box in the preferences that turned the editor black in a light
  window; now it is the whole window, and it follows the desktop unless the person says
  otherwise. The dark colours are those of OctaFlex Studio, by the same author.

  MIT License. Copyright (c) 2026 Andre Murta. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Graphics;

type
  TLook = (lkSystem, lkLight, lkDark);

  TLookColors = record
    { Behind the bars and the panels, and what is written there. }
    Face, FaceInk, Quiet, Faded, Line: TColor;
    { Lists and texts; a field to fill in. }
    Paper, Ink, Field, FieldLine: TColor;
    { A row that is chosen; what has the focus or is the tab in use. }
    Chosen, ChosenInk, Accent, AccentInk: TColor;
    Button, ButtonHot, ButtonInk: TColor;
    Menu, MenuLine: TColor;
    { The text. }
    CaretLine, Selection, LineNumber, Edge, Stop, Blame: TColor;
  end;

const
  { As they are written in the file of settings. }
  LOOK_NAMES: array[TLook] of String = ('system', 'light', 'dark');

{ Anything else is the system: a file edited by hand never stops the editor. }
function LookFrom(const AName: String): TLook;
function LookIsDark(ALook: TLook; ADesktopDark: Boolean): Boolean;

{ Where the desktop does not say, it is by how dark a window of it is. }
function DesktopIsDark: Boolean;

function LookColors(ADark: Boolean): TLookColors;

{ What a program calls 0 to 15 on its console, or a colour of uphosphorconsole in full. }
function ConsoleColor(AInk: LongInt; ADark: Boolean): TColor;

{ From 1 to 21, as WCAG counts it. }
function ContrastOf(A, B: TColor): Double;
{ AHow of B over A, from 0 to 1. }
function Mixed(A, B: TColor; AHow: Double): TColor;

implementation

uses
  Math{$IFDEF WINDOWS}, Registry{$ELSE}, DynLibs{$ENDIF};

function LookFrom(const AName: String): TLook;
begin
  for Result in TLook do
    if SameText(AName, LOOK_NAMES[Result]) then
      Exit;
  Result := lkSystem;
end;

function LookIsDark(ALook: TLook; ADesktopDark: Boolean): Boolean;
begin
  Result := (ALook = lkDark) or ((ALook = lkSystem) and ADesktopDark);
end;

{ $RRGGBB, as people write it, to the $BBGGRR of a TColor. }
function Rgb(AValue: LongWord): TColor;
begin
  Result := TColor(((AValue and $FF) shl 16) or (AValue and $FF00) or ((AValue shr 16) and $FF));
end;

function ConsoleColor(AInk: LongInt; ADark: Boolean): TColor;
const
  { Those of a terminal are made for black. On white the bright ones have to be darker, or
    the yellow of a title is not there. }
  INKS: array[Boolean, 0..15] of LongWord = (
    ($000000, $CD3131, $107C10, $8A6A00, $0451A5, $BC05BC, $05707F, $8A8A8A,
     $666666, $E03030, $0F8A3C, $A07400, $1B6FD0, $C230C2, $0A7F96, $FFFFFF),
    ($000000, $E05252, $0DBC79, $C9C910, $3B82D8, $C94FC9, $11A8CD, $CCCCCC,
     $808080, $F66060, $23D18B, $F5F543, $5AA5F5, $E07BE0, $29D8E8, $FFFFFF));
begin
  if (AInk >= 0) and (AInk <= 15) then
    Result := Rgb(INKS[ADark, AInk])
  else
    Result := Rgb(LongWord(AInk) and $FFFFFF);
end;

function LookColors(ADark: Boolean): TLookColors;
begin
  Result := Default(TLookColors);
  if ADark then
  begin
    Result.Face := Rgb($181818);
    Result.FaceInk := Rgb($CCCCCC);
    Result.Quiet := Rgb($9D9D9D);
    Result.Faded := Rgb($7A7A7A);
    Result.Line := Rgb($3C3C3C);
    Result.Paper := Rgb($1F1F1F);
    Result.Ink := Rgb($D4D4D4);
    Result.Field := Rgb($313131);
    Result.FieldLine := Rgb($4A4A4A);
    Result.Chosen := Rgb($04395E);
    Result.ChosenInk := Rgb($FFFFFF);
    Result.Accent := Rgb($0078D4);
    Result.AccentInk := Rgb($FFFFFF);
    Result.Button := Rgb($313131);
    Result.ButtonHot := Rgb($3C3C3C);
    Result.ButtonInk := Rgb($CCCCCC);
    Result.Menu := Rgb($1F1F1F);
    Result.MenuLine := Rgb($454545);
    Result.CaretLine := Rgb($2A2A2A);
    Result.Selection := Rgb($264F78);
    Result.LineNumber := Rgb($858585);
    Result.Edge := Rgb($333333);
    Result.Stop := Rgb($1B4B91);
    Result.Blame := Rgb($5A2020);
    Exit;
  end;
  Result.Face := clBtnFace;
  Result.FaceInk := clBtnText;
  Result.Quiet := clGrayText;
  Result.Faded := clGrayText;
  Result.Line := clBtnShadow;
  Result.Paper := clWindow;
  Result.Ink := clWindowText;
  Result.Field := clWindow;
  Result.FieldLine := clBtnShadow;
  Result.Chosen := clHighlight;
  Result.ChosenInk := clHighlightText;
  Result.Accent := clHighlight;
  Result.AccentInk := clHighlightText;
  Result.Button := clBtnFace;
  Result.ButtonHot := clBtnFace;
  Result.ButtonInk := clBtnText;
  Result.Menu := clMenu;
  Result.MenuLine := clBtnShadow;
  Result.CaretLine := Rgb($F4F4F4);
  Result.Selection := clHighlight;
  Result.LineNumber := clNone;
  Result.Edge := clSilver;
  Result.Stop := clNavy;
  Result.Blame := Rgb($FFC8C8);
end;

function Part(AColor: TColor; AShift: Integer): Byte;
begin
  Result := (LongWord(ColorToRGB(AColor)) shr AShift) and $FF;
end;

function Lightness(AColor: TColor): Double;

  function One(AValue: Byte): Double;
  begin
    Result := AValue / 255;
    if Result <= 0.03928 then
      Result := Result / 12.92
    else
      Result := Power((Result + 0.055) / 1.055, 2.4);
  end;

begin
  Result := 0.2126 * One(Part(AColor, 0)) + 0.7152 * One(Part(AColor, 8)) +
    0.0722 * One(Part(AColor, 16));
end;

function ContrastOf(A, B: TColor): Double;
var
  X, Y: Double;
begin
  X := Lightness(A);
  Y := Lightness(B);
  Result := (Max(X, Y) + 0.05) / (Min(X, Y) + 0.05);
end;

function Mixed(A, B: TColor; AHow: Double): TColor;

  function One(AShift: Integer): LongWord;
  begin
    Result := LongWord(EnsureRange(Round(Part(A, AShift) +
      (Integer(Part(B, AShift)) - Part(A, AShift)) * AHow), 0, 255)) shl AShift;
  end;

begin
  Result := TColor(One(0) or One(8) or One(16));
end;

{$IFDEF WINDOWS}
function DesktopIsDark: Boolean;
var
  R: TRegistry;
begin
  Result := False;
  R := TRegistry.Create(KEY_READ);
  try
    try
      if R.OpenKeyReadOnly('Software\Microsoft\Windows\CurrentVersion\Themes\Personalize') and
         R.ValueExists('AppsUseLightTheme') then
        Result := R.ReadInteger('AppsUseLightTheme') = 0;
    except
      on ERegistryException do
        { Written by hand as something else: Windows itself then takes light. }
        Result := False;
    end;
  finally
    R.Free;
  end;
end;
{$ELSE}
{$IFDEF DARWIN}
type
  { Each with the exact list of its arguments: arm64 passes those of a variadic function in
    another way. }
  TSend0 = function(Obj, Op: Pointer): Pointer; cdecl;
  TSend1 = function(Obj, Op, A: Pointer): Pointer; cdecl;

function ClassOf(Name: PAnsiChar): Pointer; cdecl; external 'objc' name 'objc_getClass';
function OpOf(Name: PAnsiChar): Pointer; cdecl; external 'objc' name 'sel_registerName';
procedure Send; cdecl; external 'objc' name 'objc_msgSend';

function DesktopIsDark: Boolean;
var
  P: Pointer;
begin
  { Not what NSApp looks like: this program may have changed that. }
  P := TSend0(@Send)(ClassOf('NSUserDefaults'), OpOf('standardUserDefaults'));
  P := TSend1(@Send)(P, OpOf('stringForKey:'),
    TSend1(@Send)(ClassOf('NSString'), OpOf('stringWithUTF8String:'),
      PAnsiChar('AppleInterfaceStyle')));
  Result := (P <> nil) and
    SameText(String(PAnsiChar(TSend0(@Send)(P, OpOf('UTF8String')))), 'Dark');
end;
{$ELSE}
var
  Asked: Boolean = False;
  Settings: Pointer = nil;
  WindowWasDark: Boolean = False;
  TextOf: function(Settings: Pointer; Key: PAnsiChar): PAnsiChar; cdecl = nil;
  FreeText: procedure(P: Pointer); cdecl = nil;

{ GNOME, and the desktops that follow it, keep the choice in GSettings. A schema that is not
  there would END THE PROGRAM, so it is looked for first. }
procedure Ask;
const
  SCHEMA = 'org.gnome.desktop.interface';
var
  Gio, Glib: TLibHandle;
  Source: function: Pointer; cdecl = nil;
  Find: function(Source: Pointer; Name: PAnsiChar; Recursive: LongInt): Pointer; cdecl = nil;
  HasKey: function(Schema: Pointer; Key: PAnsiChar): LongInt; cdecl = nil;
  Open: function(Name: PAnsiChar): Pointer; cdecl = nil;
  Found: Pointer;
begin
  Asked := True;
  WindowWasDark := Lightness(clWindow) < 0.2;
  Gio := LoadLibrary('libgio-2.0.so.0');
  Glib := LoadLibrary('libglib-2.0.so.0');
  if (Gio = NilHandle) or (Glib = NilHandle) then
    Exit;
  Pointer(Source) := GetProcedureAddress(Gio, 'g_settings_schema_source_get_default');
  Pointer(Find) := GetProcedureAddress(Gio, 'g_settings_schema_source_lookup');
  Pointer(HasKey) := GetProcedureAddress(Gio, 'g_settings_schema_has_key');
  Pointer(Open) := GetProcedureAddress(Gio, 'g_settings_new');
  Pointer(TextOf) := GetProcedureAddress(Gio, 'g_settings_get_string');
  Pointer(FreeText) := GetProcedureAddress(Glib, 'g_free');
  if not (Assigned(Source) and Assigned(Find) and Assigned(HasKey) and Assigned(Open) and
     Assigned(TextOf) and Assigned(FreeText)) or (Source() = nil) then
    Exit;
  Found := Find(Source(), SCHEMA, 1);
  if (Found <> nil) and (HasKey(Found, 'color-scheme') <> 0) then
    Settings := Open(SCHEMA);
end;

function DesktopIsDark: Boolean;
var
  P: PAnsiChar;
begin
  if not Asked then
    Ask;
  Result := WindowWasDark;
  if Settings = nil then
    Exit;
  P := TextOf(Settings, 'color-scheme');
  { 'default' is no answer: the theme of the windows is. }
  if String(P) = 'prefer-dark' then
    Result := True
  else if String(P) = 'prefer-light' then
    Result := False;
  FreeText(P);
end;
{$ENDIF}
{$ENDIF}

end.
