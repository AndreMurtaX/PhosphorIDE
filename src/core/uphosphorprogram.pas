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

  THIS RUNS ON THE MAIN THREAD, WHILE SOMEBODY TYPES, and two rules come from that.
  A FILE ON ANOTHER COMPUTER IS NOT LOOKED FOR, unless the program itself is there:
  `include "\\\\server\\share\\a.bas"` with that server off held the whole window for 21
  seconds, measured 2026-12-30, and opening somebody's program is no reason to call
  a computer it names. And A FILE THAT DID NOT CHANGE IS NOT READ AGAIN: its date to
  the tick and its size are compared, and what was found in it is kept.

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
  { A line where a variable or a field that holds a handle may change. }
  TSetLine = record
    Line: Integer;
    Text: String;
  end;
  TSetLines = array of TSetLine;

  TProgramFile = record
    Path: String;            // absolute
    Shown: String;           // as the host writes it
    { Other ways the host may write it: the program included by its own library is
      read again under the name it has there. }
    Also: array of String;
    Funcs: TOutlineFuncs;
    Incs: TIncludeLines;
    Targets: array of Integer;   // the file of each of Incs, or -1
    Sets: TSetLines;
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

{ Is APath in another computer, and AFrom not in the same place of it? Answered from
  the name and from what Windows knows of a drive, without looking for the file. }
function OnAnotherComputer(const AFrom, APath: String): Boolean;

{ Every spelling the host may give a file of the program. }
function ShownPaths(const AFiles: TProgramFiles): TStringArray;

{ Which file and definition a call reaches: the first of that name that takes
  AArgCount values (negative: any), IN THE ORDER THE HOST READS THEM, where an
  included file stands in the place of its `include`. A program that includes a
  library with `pick()` and then has its own runs the library's. False when none
  does. }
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

{ The fields that may stand after AOwner at line ALine, as they were declared, comma
  between them. ALines is the text of the first of AFiles.

  PHOSPHOR DOES NOT DECLARE WHAT A HANDLE HOLDS, so this reads what the program
  does: `e@ = enemy@(...)`, or that as the default of a field, makes `e@` an enemy.
  Several makers give the fields of each. A local is looked for in its own routine,
  and any other variable outside the ones that have a name like it.

  When it cannot be known the answer is every field of every type: no maker found, a
  parameter, which is whatever the caller sent, a value that did not come from a
  maker, a `swap`. It is longer than it should be, and leaves nothing out. What is not
  seen is a program that includes the file on the screen and changes its variables. }
function FieldsFor(const AFiles: TProgramFiles; ALines: TStrings;
  const AOwner: String; ALine: Integer): String;

{ How many types have the field AField that may stand there, and the first of them. }
function FindField(const AFiles: TProgramFiles; ALines: TStrings;
  const AOwner: String; ALine: Integer; const AField: String;
  out AFile, AFunc: Integer): Integer;

implementation

uses
  {$IFDEF WINDOWS}Windows,{$ELSE}BaseUnix,{$ENDIF}
  LazFileUtils, LazUTF8, uphosphorfold, uphosphorcomplete, utextfile;

type
  TIntegers = array of Integer;

  { What was found in a file of the disk, and what the file was then. }
  TKept = record
    Path: String;
    Stamp, Size: Int64;
    Funcs: TOutlineFuncs;
    Incs: TIncludeLines;
    Sets: TSetLines;
  end;

var
  { Of the main thread only, as all of this unit is. }
  Kept: array of TKept;

{ False for what is not an ordinary file: to read from a pipe is to wait. }
function StampOf(const APath: String; out AStamp, ASize: Int64): Boolean;
{$IFDEF WINDOWS}
var
  D: TWin32FileAttributeData;
begin
  D := Default(TWin32FileAttributeData);
  Result := GetFileAttributesExW(PWideChar(UTF8Decode(APath)), GetFileExInfoStandard, @D) and
    (D.dwFileAttributes and FILE_ATTRIBUTE_DIRECTORY = 0);
  AStamp := Int64(D.ftLastWriteTime);
  ASize := (Int64(D.nFileSizeHigh) shl 32) or D.nFileSizeLow;
end;
{$ELSE}
var
  D: Stat;
begin
  D := Default(Stat);
  Result := (fpStat(APath, D) = 0) and fpS_ISREG(D.st_mode);
  AStamp := Int64(D.st_mtime) * 1000000000 +
    {$IFDEF DARWIN}D.st_mtimensec{$ELSE}D.st_mtime_nsec{$ENDIF};
  ASize := D.st_size;
end;
{$ENDIF}

function OnAnotherComputer(const AFrom, APath: String): Boolean;
{$IFDEF WINDOWS}
var
  Drive: String;
begin
  { \\?\C:\a.bas is a file of this computer, written the long way. }
  if (Copy(APath, 1, 4) = '\\?\') and (Copy(APath, 6, 1) = ':') then
    Exit(OnAnotherComputer(AFrom, Copy(APath, 5, MaxInt)));
  Drive := ExtractFileDrive(ExpandFileNameUTF8(APath));
  if (AFrom <> '') and
     (CompareText(Drive, ExtractFileDrive(ExpandFileNameUTF8(AFrom))) = 0) then
    Exit(False);
  Result := (Copy(Drive, 1, 2) = '\\') or
    (GetDriveTypeW(PWideChar(UTF8Decode(Drive + '\'))) = DRIVE_REMOTE);
end;
{$ELSE}
begin
  { A folder of another computer has an ordinary name here. }
  Result := False;
end;
{$ENDIF}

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

function ScanSets(ALines: TStrings): TSetLines;
var
  I, N: Integer;
begin
  Result := nil;
  SetLength(Result, ALines.Count);
  N := 0;
  for I := 0 to ALines.Count - 1 do
    if Pos('@', ALines[I]) > 0 then
    begin
      Result[N].Line := I + 1;
      Result[N].Text := ALines[I];
      Inc(N);
    end;
  SetLength(Result, N);
end;

{ What is in a file: of its tab when it has one, or of the disk, when ADisk. }
function LookInto(const APath: String; AOpenText: TOpenTextFunc; ADisk: Boolean;
  out AFuncs: TOutlineFuncs; out AIncs: TIncludeLines;
  out ASets: TSetLines): Boolean;
var
  Stamp, Size: Int64;
  I: Integer;
  Text: String;
  L: TStringList;
begin
  Result := False;
  AFuncs := nil;
  AIncs := nil;
  ASets := nil;
  L := TStringList.Create;
  try
    if Assigned(AOpenText) and AOpenText(APath, L) then
    begin
      AFuncs := ScanOutline(L);
      AIncs := ScanIncludes(L);
      ASets := ScanSets(L);
      Exit(True);
    end;

    if not ADisk or not StampOf(APath, Stamp, Size) or (Size > MaxProgramFileSize) then
      Exit;
    I := High(Kept);
    while (I >= 0) and (Kept[I].Path <> APath) do
      Dec(I);
    if (I < 0) or (Kept[I].Stamp <> Stamp) or (Kept[I].Size <> Size) then
    begin
      try
        Text := ReadWholeFile(APath);
      except
        { Somebody else has it open, or it went away. The host will say so. }
        on E: Exception do
          Exit;
      end;
      if Copy(Text, 1, 3) = #$EF#$BB#$BF then
        Delete(Text, 1, 3);
      SplitLines(Text, L);
      if I < 0 then
      begin
        if Length(Kept) >= 2 * MaxProgramFiles then
          Kept := nil;
        I := Length(Kept);
        SetLength(Kept, I + 1);
        Kept[I].Path := APath;
      end;
      Kept[I].Stamp := Stamp;
      Kept[I].Size := Size;
      Kept[I].Funcs := ScanOutline(L);
      Kept[I].Incs := ScanIncludes(L);
      Kept[I].Sets := ScanSets(L);
    end;
    AFuncs := Kept[I].Funcs;
    AIncs := Kept[I].Incs;
    ASets := Kept[I].Sets;
    Result := True;
  finally
    L.Free;
  end;
end;

function ScanProgram(const APath: String; ALines: TStrings;
  AOpenText: TOpenTextFunc): TProgramFiles;

  procedure Follow(AIndex: Integer; const AFrom: String;
    var AFiles: TProgramFiles; var AReread: Boolean); forward;

  function Add(const AShown, AFull: String; const AFuncs: TOutlineFuncs;
    const AIncs: TIncludeLines; const ASets: TSetLines; var AFiles: TProgramFiles;
    var AReread: Boolean): Integer;
  var
    I: Integer;
  begin
    Result := Length(AFiles);
    SetLength(AFiles, Result + 1);
    AFiles[Result].Shown := AShown;
    AFiles[Result].Path := AFull;
    AFiles[Result].Funcs := AFuncs;
    AFiles[Result].Incs := AIncs;
    AFiles[Result].Sets := ASets;
    SetLength(AFiles[Result].Targets, Length(AIncs));
    for I := 0 to High(AIncs) do
      AFiles[Result].Targets[I] := -1;
    Follow(Result, AShown, AFiles, AReread);
  end;

  { The includes of a file that the host has under the name AFrom. }
  procedure Follow(AIndex: Integer; const AFrom: String;
    var AFiles: TProgramFiles; var AReread: Boolean);
  var
    I, J, K: Integer;
    Shown, Path: String;
    Funcs: TOutlineFuncs;
    Incs: TIncludeLines;
    Sets: TSetLines;
    Far, There: Boolean;
  begin
    for I := 0 to High(AFiles[AIndex].Incs) do
    begin
      Shown := IncludedPath(AFrom, AFiles[AIndex].Incs[I].Name);
      if Shown = '' then
        Continue;
      Path := ExpandFileNameUTF8(Shown);
      K := FileInProgram(AFiles, Path);
      if K >= 0 then
      begin
        AFiles[AIndex].Targets[I] := K;
        There := Shown = AFiles[K].Shown;
        for J := 0 to High(AFiles[K].Also) do
          There := There or (Shown = AFiles[K].Also[J]);
        { Only the program is read twice; a library is passed over the second time. }
        if (K = 0) and not There then
        begin
          SetLength(AFiles[K].Also, Length(AFiles[K].Also) + 1);
          AFiles[K].Also[High(AFiles[K].Also)] := Shown;
        end;
        { THE HOST READS THE PROGRAM ONCE MORE when a library of its own includes
          it, and what it includes then has a name that goes through there. }
        if (K = 0) and not AReread then
        begin
          AReread := True;
          Follow(0, Shown, AFiles, AReread);
        end;
        Continue;
      end;
      if Length(AFiles) >= MaxProgramFiles then
        Continue;
      { A file of another computer is in the program all the same: its name is
        what an error and a breakpoint need. }
      Far := OnAnotherComputer(APath, Path);
      if not LookInto(Path, AOpenText, not Far, Funcs, Incs, Sets) and not Far then
        Continue;
      K := Add(Shown, Path, Funcs, Incs, Sets, AFiles, AReread);
      AFiles[AIndex].Targets[I] := K;
    end;
  end;

var
  Full: String;
  Funcs: TOutlineFuncs;
  Incs: TIncludeLines;
  Sets: TSetLines;
  Reread: Boolean;
begin
  Result := nil;
  Full := '';
  if APath <> '' then
    Full := ExpandFileNameUTF8(APath);
  if ALines <> nil then
  begin
    Funcs := ScanOutline(ALines);
    Incs := ScanIncludes(ALines);
    Sets := ScanSets(ALines);
  end
  else if not LookInto(Full, AOpenText, True, Funcs, Incs, Sets) then
    Exit;
  Reread := False;
  Add(APath, Full, Funcs, Incs, Sets, Result, Reread);
end;

function ShownPaths(const AFiles: TProgramFiles): TStringArray;
var
  I, J: Integer;
begin
  Result := nil;
  for I := 0 to High(AFiles) do
  begin
    Insert(AFiles[I].Shown, Result, Length(Result));
    for J := 0 to High(AFiles[I].Also) do
      Insert(AFiles[I].Also[J], Result, Length(Result));
  end;
end;

function FindInProgram(const AFiles: TProgramFiles; const AName: String;
  AArgCount: Integer; out AFile, AFunc: Integer): Boolean;
var
  Want: String;
  Seen: array of Boolean;
  FoundFile, FoundFunc: Integer;

  function Visit(AIndex: Integer): Boolean;
  var
    I, K: Integer;

    { The includes above this place. }
    function Before(ALine, AColumn: Integer): Boolean;
    var
      T: Integer;
    begin
      Result := False;
      while (K <= High(AFiles[AIndex].Incs)) and
            ((AFiles[AIndex].Incs[K].Line < ALine) or
             ((AFiles[AIndex].Incs[K].Line = ALine) and
              (AFiles[AIndex].Incs[K].Column < AColumn))) do
      begin
        T := AFiles[AIndex].Targets[K];
        Inc(K);
        if (T >= 0) and not Seen[T] then
        begin
          Seen[T] := True;
          if Visit(T) then
            Exit(True);
        end;
      end;
    end;

  begin
    K := 0;
    for I := 0 to High(AFiles[AIndex].Funcs) do
    begin
      if Before(AFiles[AIndex].Funcs[I].Line, AFiles[AIndex].Funcs[I].Column) then
        Exit(True);
      if (AFiles[AIndex].Funcs[I].Name = Want) and
         TakesArgs(AFiles[AIndex].Funcs[I], AArgCount) then
      begin
        FoundFile := AIndex;
        FoundFunc := I;
        Exit(True);
      end;
    end;
    Result := Before(MaxInt, 0);
  end;

begin
  Want := LowerCase(AName);
  FoundFile := -1;
  FoundFunc := -1;
  Seen := nil;
  SetLength(Seen, Length(AFiles));
  { The program is not marked: a library that includes it back gets it once more,
    and that is what the host does. }
  Result := (Want <> '') and (Length(AFiles) > 0) and Visit(0);
  AFile := FoundFile;
  AFunc := FoundFunc;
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

{ The types whose fields may stand after AOwner, as pairs of a file and a definition. }
function TypesOf(const AFiles: TProgramFiles; ALines: TStrings;
  const AOwner: String; ALine: Integer): TIntegers;
var
  Makers: String;          // `,enemy@,point@,`
  Unknown: Boolean;
  Within: Integer;         // the routine whose local it is, or -1

  function IsMaker(const AName: String): Boolean;
  var
    I, J: Integer;
  begin
    for I := 0 to High(AFiles) do
      for J := 0 to High(AFiles[I].Funcs) do
        if (AFiles[I].Funcs[J].Kind = okType) and (AFiles[I].Funcs[J].Name = AName) then
          Exit(True);
    Result := False;
  end;

  { Is the variable of this name at that line the one that is asked about? }
  function SameVariable(AFile, ALineNo: Integer): Boolean;
  var
    At: Integer;
  begin
    At := FuncAtLine(AFiles[AFile].Funcs, ALineNo);
    if Within >= 0 then
      Exit((AFile = 0) and (At = Within));
    Result := (At < 0) or not IsParamOrLocal(AFiles[AFile].Funcs[At], AOwner);
  end;

  { What is done to the owner in one line. ONLY WHAT IS KNOWN TO KEEP THE TYPE IS LET
    PASS: `owner = maker@(...)` and nothing after it, or a comparison. A `swap`, a
    `for each`, any other value: from then on it may be anything. The list of what
    changes a variable was tried first, and a judge found eight ways that were not
    in it, on 2026-12-30. }
  procedure Look(const ALineText: String);
  const
    ASKS = ',if,elseif,while,until,return,print,println,case,select,';
  var
    W: TLineWalk;
    Step, Level: Integer;
    Word, Maker, Statement: String;
  begin
    WalkLine(W, ALineText);
    Step := 0;
    Level := 0;
    Maker := '';
    Statement := '';
    while WalkNext(W) and not Unknown do
    begin
      Word := W.Word;
      if W.AtStatement and (W.Token = wtWord) then
        Statement := Word;
      case Step of
        1:
          if (W.Token = wtSymbol) and (Word = '=') and
             (Pos(',' + Statement + ',', ASKS) = 0) then
          begin
            Step := 2;
            Continue;
          end
          else
            Step := 0;
        2:
          begin
            Maker := Word;
            Unknown := (W.Token <> wtWord) or not IsMaker(Maker);
            Step := 3;
          end;
        3:
          begin
            Unknown := (W.Token <> wtSymbol) or (Word <> '(');
            Level := W.Depth;
            Step := 4;
          end;
        4:
          if W.Depth < Level then
            Step := 5;
        5:
          begin
            Unknown := (Word[1] in ['.', '[']);
            Makers := Makers + Maker + ',';
            Step := 0;
          end;
      end;
      if (W.Token = wtWord) and ((Word = AOwner) or (Word = '.' + AOwner)) then
      begin
        if (Statement = 'swap') or (Statement = 'for') then
          Unknown := True;
        if Step = 0 then
          Step := 1;
      end;
    end;
    if Step = 5 then
      Makers := Makers + Maker + ','
    else if Step > 1 then
      Unknown := True;           // it goes on in the next line
  end;

  { Is the owner in this line the one that is asked about, or a field? }
  function Concerns(AFile, ALineNo: Integer; const ALineText: String): Boolean;
  var
    Low: String;
  begin
    Low := LowerCase(ALineText);
    Result := (Pos(AOwner, Low) > 0) and
      ((Pos('.' + AOwner, Low) > 0) or SameVariable(AFile, ALineNo));
  end;

  procedure Collect(AAll: Boolean);
  var
    I, J: Integer;
  begin
    for I := 0 to High(AFiles) do
      for J := 0 to High(AFiles[I].Funcs) do
        if (AFiles[I].Funcs[J].Kind = okType) and
           (AAll or (Pos(',' + AFiles[I].Funcs[J].Name + ',', Makers) > 0)) then
        begin
          SetLength(Result, Length(Result) + 2);
          Result[High(Result) - 1] := I;
          Result[High(Result)] := J;
        end;
  end;

var
  I, J, K, At: Integer;
begin
  Result := nil;
  if Length(AFiles) = 0 then
    Exit;
  Makers := ',';
  Unknown := AOwner = '';
  Within := -1;
  if AOwner <> '' then
  begin
    At := FuncAtLine(AFiles[0].Funcs, ALine);
    if (At >= 0) and IsParamOrLocal(AFiles[0].Funcs[At], AOwner) then
    begin
      Within := At;
      Unknown := NameListed(AFiles[0].Funcs[At].Names, AOwner);
    end;
  end;
  if not Unknown then
  begin
    for I := 0 to ALines.Count - 1 do
      if Concerns(0, I + 1, ALines[I]) then
        Look(ALines[I]);
    for I := 0 to High(AFiles) do
    begin
      { A library changes the variables of the program too. }
      if I > 0 then
        for J := 0 to High(AFiles[I].Sets) do
          if Concerns(I, AFiles[I].Sets[J].Line, AFiles[I].Sets[J].Text) then
            Look(AFiles[I].Sets[J].Text);
      { And the defaults of the fields. }
      for J := 0 to High(AFiles[I].Funcs) do
        if AFiles[I].Funcs[J].Kind = okType then
          for K := 0 to High(AFiles[I].Funcs[J].Items) do
            if Pos(AOwner, LowerCase(AFiles[I].Funcs[J].Items[K])) > 0 then
              Look(AFiles[I].Funcs[J].Items[K]);
    end;
  end;
  if not Unknown then
    Collect(False);
  if Length(Result) = 0 then
    Collect(True);
end;

function FieldsFor(const AFiles: TProgramFiles; ALines: TStrings;
  const AOwner: String; ALine: Integer): String;
var
  Types: TIntegers;
  Seen: String;
  I, K: Integer;
  L: TStringList;
begin
  Result := '';
  Seen := ',';
  Types := TypesOf(AFiles, ALines, AOwner, ALine);
  L := TStringList.Create;
  try
    L.Delimiter := ',';
    for I := 0 to Length(Types) div 2 - 1 do
    begin
      L.DelimitedText := AFiles[Types[2 * I]].Funcs[Types[2 * I + 1]].Names;
      for K := 0 to L.Count - 1 do
        if Pos(',' + LowerCase(L[K]) + ',', Seen) = 0 then
        begin
          Seen := Seen + LowerCase(L[K]) + ',';
          if Result <> '' then
            Result := Result + ',';
          Result := Result + L[K];
        end;
    end;
  finally
    L.Free;
  end;
end;

function FindField(const AFiles: TProgramFiles; ALines: TStrings;
  const AOwner: String; ALine: Integer; const AField: String;
  out AFile, AFunc: Integer): Integer;
var
  Types: TIntegers;
  I: Integer;
begin
  Result := 0;
  AFile := -1;
  AFunc := -1;
  Types := TypesOf(AFiles, ALines, AOwner, ALine);
  for I := 0 to Length(Types) div 2 - 1 do
    if NameListed(AFiles[Types[2 * I]].Funcs[Types[2 * I + 1]].Names, AField) then
    begin
      Inc(Result);
      if Result = 1 then
      begin
        AFile := Types[2 * I];
        AFunc := Types[2 * I + 1];
      end;
    end;
end;

end.
