unit uphosphorprogram;

{ A program and the files it includes, seen from the editor.

  Phosphor has had `include "file"` since 2026-12-28, and until 2026-12-30 this
  editor did not know it: F12 on a function of a library said there was none, an
  error inside one could not be jumped to, and a breakpoint in one was never sent.
  All three ask one question, which files is this program made of, and it is
  answered here.

  THE RULES ARE PHOSPHOR'S (host/console/PhosphorFileInclude.pas#TFileIncludes.Load):
  a name is relative to the FILE IT IS WRITTEN IN, a file counts once, and a cycle
  ends. Shown is the path as the host spells it in an error, the directory of the
  file that included it with the name after it, nothing resolved. It is what
  uphosphormsg needs to know a location when it sees one.

  THE TEXT MAY COME FROM A TAB. The caller is asked first, because a library open
  beside the program is a version the disk does not have yet.

  NO LCL IN HERE, for the reason uphosphoroutline has none.

  MIT License. Copyright (c) 2026 Andre Murta. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, uphosphoroutline;

const
  { The host refuses the hundred and first
    (engine/PhosphorCompiler.pas#TPhosphorCompiler.ParseInclude counts to its own
    limit); this one only keeps a keystroke cheap. }
  MaxProgramFiles = 200;
  { A library larger than this is not read while somebody is typing. }
  MaxProgramFileSize = 4 * 1024 * 1024;

type
  TProgramFile = record
    Path: String;            // absolute
    Shown: String;           // as the host writes it
    Funcs: TOutlineFuncs;
  end;
  { The program itself is first, and the rest are in the order they are read. }
  TProgramFiles = array of TProgramFile;

  { Fill ALines with the text of APath if it is open in the editor. }
  TOpenTextFunc = function(const APath: String; ALines: TStrings): Boolean of object;

{ APath as the user knows it, '' for a buffer with no file: then an `include` is
  relative to nothing and is not followed. ALines nil means the text on disk, which
  is what a run reads. AOpenText may be nil. A file that is not there is left out; the
  host is who complains. }
function ScanProgram(const APath: String; ALines: TStrings;
  AOpenText: TOpenTextFunc): TProgramFiles;

{ The file an include names, or '' when it cannot be said. }
function IncludedPath(const AFrom, AName: String): String;

{ Which file and definition a call reaches: the first of that name that takes
  AArgCount values (negative: any). False when none does. }
function FindInProgram(const AFiles: TProgramFiles; const AName: String;
  AArgCount: Integer; out AFile, AFunc: Integer): Boolean;

{ The index of the file APath names, or -1. }
function FileInProgram(const AFiles: TProgramFiles; const APath: String): Integer;

{ IS THE CARET AFTER THE DOT OF A RECORD, and of which one?

  AStart is where the name being typed begins, as PrefixAtCaret answers it. AOwner
  is the variable or field before the dot, folded, `e@`, and '' when what is there is
  `a@[1]` or `f@()`, which name none. The dot belongs to what ends in `@`, `]` or `)`
  with no space around it, so `2.` is a number and `x .y` is nothing. }
function FieldAtCaret(const ALine: String; AStart: Integer;
  out AOwner: String): Boolean;

{ The fields that may stand after AOwner, folded, comma between them.

  PHOSPHOR DOES NOT DECLARE WHAT A HANDLE HOLDS, so this reads what the program
  does: `e@ = enemy@(...)` anywhere in ALines, or as the default of a field, makes
  `e@` an enemy. Several makers give the fields of each. With no maker found the
  answer is every field of every type, which is longer than it should be and never
  wrong. }
function FieldsFor(const AFiles: TProgramFiles; ALines: TStrings;
  const AOwner: String): String;

implementation

uses
  LazFileUtils, LazUTF8, uphosphorfold, uphosphorcomplete, utextfile;

function IncludedPath(const AFrom, AName: String): String;
begin
  if (AName = '') or (Pos(#0, AName) > 0) then
    Exit('');
  if (AName[1] in ['/', '\']) or ((Length(AName) > 1) and (AName[2] = ':')) then
    Exit(AName);
  if AFrom = '' then
    Exit('');
  Result := ExtractFilePath(AFrom) + AName;
end;

function FileInProgram(const AFiles: TProgramFiles; const APath: String): Integer;
var
  I: Integer;
begin
  if APath <> '' then
    for I := 0 to High(AFiles) do
      if CompareFilenames(AFiles[I].Path, APath) = 0 then
        Exit(I);
  Result := -1;
end;

function ReadLines(const APath: String; ALines: TStrings;
  AOpenText: TOpenTextFunc): Boolean;
var
  Text: String;
begin
  Result := Assigned(AOpenText) and AOpenText(APath, ALines);
  if Result then
    Exit;
  if not FileExistsUTF8(APath) or (FileSizeUtf8(APath) > MaxProgramFileSize) then
    Exit;
  try
    Text := ReadWholeFile(APath);
  except
    { Somebody else has it open, or it went away. The host will say so. }
    on E: Exception do
      Exit;
  end;
  if Copy(Text, 1, 3) = #$EF#$BB#$BF then
    Delete(Text, 1, 3);
  SplitLines(Text, ALines);
  Result := True;
end;

function ScanProgram(const APath: String; ALines: TStrings;
  AOpenText: TOpenTextFunc): TProgramFiles;

  procedure Add(const AShown: String; AText: TStrings; var AFiles: TProgramFiles);
  var
    N, I: Integer;
    Incs: TIncludeLines;
    Shown, Path: String;
    Text: TStringList;
  begin
    N := Length(AFiles);
    SetLength(AFiles, N + 1);
    AFiles[N].Shown := AShown;
    if AShown <> '' then
      AFiles[N].Path := ExpandFileNameUTF8(AShown)
    else
      AFiles[N].Path := '';
    AFiles[N].Funcs := ScanOutline(AText);

    Incs := ScanIncludes(AText);
    for I := 0 to High(Incs) do
    begin
      if Length(AFiles) >= MaxProgramFiles then
        Exit;
      Shown := IncludedPath(AShown, Incs[I].Name);
      if Shown = '' then
        Continue;
      Path := ExpandFileNameUTF8(Shown);
      if FileInProgram(AFiles, Path) >= 0 then
        Continue;
      Text := TStringList.Create;
      try
        if ReadLines(Path, Text, AOpenText) then
          Add(Shown, Text, AFiles);
      finally
        Text.Free;
      end;
    end;
  end;

var
  Text: TStringList;
begin
  Result := nil;
  if ALines <> nil then
  begin
    Add(APath, ALines, Result);
    Exit;
  end;
  Text := TStringList.Create;
  try
    if ReadLines(APath, Text, AOpenText) then
      Add(APath, Text, Result);
  finally
    Text.Free;
  end;
end;

function FindInProgram(const AFiles: TProgramFiles; const AName: String;
  AArgCount: Integer; out AFile, AFunc: Integer): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(AFiles) do
  begin
    AFile := I;
    AFunc := FindOutlineFunc(AFiles[I].Funcs, AName, AArgCount);
    if AFunc >= 0 then
      Exit(True);
  end;
  AFile := -1;
  AFunc := -1;
  Result := False;
end;

function FieldAtCaret(const ALine: String; AStart: Integer;
  out AOwner: String): Boolean;
var
  Ignored: Integer;
begin
  AOwner := '';
  Result := (AStart > 2) and (AStart <= Length(ALine) + 1) and
    (ALine[AStart - 1] = '.') and (ALine[AStart - 2] in ['@', ']', ')']);
  if Result and (ALine[AStart - 2] = '@') then
    AOwner := LowerCase(PrefixAtCaret(ALine, AStart - 1, Ignored));
end;

function FieldsFor(const AFiles: TProgramFiles; ALines: TStrings;
  const AOwner: String): String;
var
  Makers: String;          // `,enemy@,point@,`
  Any: Boolean;
  Seen: String;

  { `owner = maker@(` in these lines. }
  procedure Look(AText: TStrings);
  var
    W: TLineWalk;
    I, Step: Integer;
    Word, Maker: String;
  begin
    for I := 0 to AText.Count - 1 do
    begin
      WalkLine(W, AText[I]);
      Step := 0;
      while WalkNext(W) do
      begin
        Word := W.Word;
        if (Word <> '') and (Word[1] = '.') and (Length(Word) > 1) then
          Delete(Word, 1, 1);
        if (W.Token = wtWord) and (Step <> 2) then
        begin
          Step := Ord(Word = AOwner);
          Continue;
        end;
        case Step of
          1: Step := 2 * Ord((W.Token = wtSymbol) and (Word = '='));
          2:
            begin
              Maker := Word;
              Step := 3 * Ord(W.Token = wtWord);
            end;
          3:
            begin
              if (W.Token = wtSymbol) and (Word = '(') then
                Makers := Makers + Maker + ',';
              Step := 0;
            end;
        end;
      end;
    end;
  end;

  procedure Collect(AAll: Boolean);
  var
    I, J, K: Integer;
    L: TStringList;
  begin
    L := TStringList.Create;
    try
      L.Delimiter := ',';
      for I := 0 to High(AFiles) do
        for J := 0 to High(AFiles[I].Funcs) do
        begin
          if AFiles[I].Funcs[J].Kind <> okType then
            Continue;
          if not AAll and (Pos(',' + AFiles[I].Funcs[J].Name + ',', Makers) = 0) then
            Continue;
          Any := True;
          L.DelimitedText := AFiles[I].Funcs[J].Names;
          for K := 0 to L.Count - 1 do
            if Pos(',' + L[K] + ',', Seen) = 0 then
              Seen := Seen + L[K] + ',';
        end;
    finally
      L.Free;
    end;
  end;

var
  I, J, K: Integer;
  Items: TStringList;
begin
  Makers := ',';
  Seen := ',';
  Any := False;
  if AOwner <> '' then
  begin
    Look(ALines);
    { And the defaults of the fields, which may be in another file. }
    Items := TStringList.Create;
    try
      for I := 0 to High(AFiles) do
        for J := 0 to High(AFiles[I].Funcs) do
          if AFiles[I].Funcs[J].Kind = okType then
            for K := 0 to High(AFiles[I].Funcs[J].Items) do
              Items.Add(AFiles[I].Funcs[J].Items[K]);
      Look(Items);
    finally
      Items.Free;
    end;
    Collect(False);
  end;
  if not Any then
    Collect(True);
  Result := Copy(Seen, 2, Length(Seen) - 2);
end;

end.
