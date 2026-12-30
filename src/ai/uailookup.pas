unit uailookup;

{ What the assistant is told of Phosphor, and what its tool look_up answers. The text is
  in uaiguide, which a script writes from Phosphor's own pages; here is only how it is
  read. The signatures come from uphosphorlang, so that a name the pages forgot has an
  answer too. }

{$mode objfpc}{$H+}

interface

{ The language, every built-in and three whole programs: it goes before each conversation. }
function AiGuide: String;

{ A built-in, a page ("dict", "gui-button"), a part of the language ("arrays"), or words to
  look for. There is always an answer, and one of nothing found says where to look. }
function AiLookUp(const AWhat: String): String;

const
  { The most that one answer brings, in bytes. The largest page has 34 KB. }
  MostLookedUp = 36 * 1024;

implementation

uses
  SysUtils, Classes, uphosphorlang, uaiguide;

const
  NameChars = ['a'..'z', 'A'..'Z', '0'..'9', '_', '$', '%', '@', '?'];

function Joined(AFirst, ACount: Integer): String;
var
  Lines: TStringList;
  I: Integer;
begin
  Lines := TStringList.Create;
  try
    Lines.LineBreak := #10;
    for I := AFirst to AFirst + ACount - 1 do Lines.Add(GuideLines[I]);
    Result := Lines.Text;
  finally
    Lines.Free;
  end;
end;

function AiGuide: String;
begin
  Result := Joined(0, ExamplesEnd);
end;

{ Whether the name stands in the line as a whole word: `left$` is not in `aleft$(`. }
function Mentions(const ALine, AName: String): Boolean;
var
  At, From: Integer;
begin
  Result := False;
  From := 1;
  repeat
    At := Pos(AName, ALine, From);
    if At = 0 then Exit;
    if ((At = 1) or not (ALine[At - 1] in NameChars)) and
       ((At + Length(AName) > Length(ALine)) or
        not (ALine[At + Length(AName)] in NameChars)) then Exit(True);
    From := At + 1;
  until False;
end;

function CutAt(const AText: String): String;
var
  I: Integer;
begin
  if Length(AText) <= MostLookedUp then Exit(AText);
  I := MostLookedUp;
  while (I > 1) and (AText[I] <> #10) do Dec(I);
  Result := Copy(AText, 1, I) + '(there is more: ask for one name)'#10;
end;

function FirstCell(const ALine: String): String;
var
  At: Integer;
begin
  Result := '';
  if (ALine = '') or (ALine[1] <> '|') then Exit;
  At := Pos(' | ', ALine, 2);
  if At > 0 then Result := Copy(ALine, 1, At);
end;

function OfBuiltin(const AName: String): String;
var
  Codes: TPhosphorWordList;
  Page, I, Others: Integer;
  Line, Rows, More, Pages: String;
begin
  Codes := PhosphorSignatures(AName);
  Result := AName + #10;
  if Length(Codes) > 0 then
  begin
    Result := Result + 'arguments, by kind ($ text, n number, % integer, @ handle, ? boolean):';
    for I := 0 to High(Codes) do
      Result := Result + ' ' + AName + '(' + Codes[I] + ')';
    Result := Result + #10;
  end;
  Rows := '';
  More := '';
  Pages := '';
  Others := 0;
  for Page := 0 to High(GuidePages) do
    for I := GuidePages[Page].First to GuidePages[Page].First + GuidePages[Page].Count - 1 do
    begin
      Line := LowerCase(GuideLines[I]);
      if not Mentions(Line, AName) then Continue;
      if Mentions(FirstCell(Line), AName) then
        Rows := Rows + GuidePages[Page].Name + ': ' + GuideLines[I] + #10
      else if Others < 12 then
      begin
        Inc(Others);
        More := More + GuidePages[Page].Name + ': ' + GuideLines[I] + #10;
      end;
      if Pos(', ' + GuidePages[Page].Name + ',', ', ' + Pages + ',') = 0 then
      begin
        if Pages <> '' then Pages := Pages + ', ';
        Pages := Pages + GuidePages[Page].Name;
      end;
    end;
  if Rows <> '' then Result := Result + #10 + Rows;
  if More <> '' then Result := Result + #10'also:'#10 + More;
  if Pages <> '' then Result := Result + #10'pages: ' + Pages + #10;
end;

function Search(const AWhat: String): String;
var
  Tier: TPhosphorTier;
  Words: TPhosphorWordList;
  Names, Pages: String;
  I, Page, Found: Integer;
begin
  Names := '';
  Found := 0;
  for Tier := Low(TPhosphorTier) to High(TPhosphorTier) do
  begin
    Words := PhosphorBuiltins(Tier);
    for I := 0 to High(Words) do
      if (Pos(AWhat, LowerCase(Words[I])) > 0) and (Found < 80) then
      begin
        Inc(Found);
        Names := Names + ' ' + Words[I];
      end;
  end;
  Pages := '';
  Found := 0;
  for Page := 0 to High(GuidePages) do
    for I := GuidePages[Page].First to GuidePages[Page].First + GuidePages[Page].Count - 1 do
      if (Found < 30) and (Pos(AWhat, LowerCase(GuideLines[I])) > 0) then
      begin
        Inc(Found);
        Pages := Pages + GuidePages[Page].Name + ': ' + GuideLines[I] + #10;
      end;
  Result := '';
  if Names <> '' then Result := 'names with it:' + Names + #10;
  if Pages <> '' then Result := Result + #10 + Pages;
  if Result <> '' then Exit;
  Result := 'Phosphor has nothing called "' + AWhat + '". The pages are:';
  for Page := 0 to High(GuidePages) do
    Result := Result + ' ' + GuidePages[Page].Name + ';';
end;

function AiLookUp(const AWhat: String): String;
var
  What, Name: String;
  I, At: Integer;
begin
  What := LowerCase(Trim(AWhat));
  At := Pos('(', What);
  if At > 1 then What := Trim(Copy(What, 1, At - 1));
  if What = '' then Exit('Say what to look for.');

  if IsPhosphorBuiltin(What) then Exit(CutAt(OfBuiltin(What)));
  for I := 0 to High(GuidePages) do
  begin
    Name := GuidePages[I].Name;
    if (Name = What) or (Name = 'language: ' + What) then
      Exit(CutAt(Joined(GuidePages[I].First, GuidePages[I].Count)));
  end;
  Result := CutAt(Search(What));
end;

end.
