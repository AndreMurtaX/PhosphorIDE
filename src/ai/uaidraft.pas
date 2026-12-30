unit uaidraft;

{ FROM THE ASSISTANT OF OCTAFLEX STUDIO, by the same author, and changed for programs
  made of one file and what it includes.

  The program as the assistant sees and changes it. The texts are in the memory: no file
  of the person changes until they accept.

  WHICH FILES. The program, what it includes, what the AI made, and what the person said
  yes to. Any other file is a question, EAiAsk, with its name; and hidden files, keys and
  databases are not even that. An `include` that the AI writes is held to the same rule
  before anything is compiled, because an error of the compiler may quote the text of the
  file it opened.

  THE PATHS the AI uses begin at the nearest folder that holds the program and all it
  includes, so that `include "../lib/x.bas"` works in the copy. When that folder would be
  a whole drive, or the home of the person, it is the folder of the program instead: then
  the program is checked and not run, and so it is when something it includes is in
  another drive.

  THE PERSON GOES ON TYPING while the AI works. When the two changed different parts of a
  file, both changes are kept. When they changed the same part, the change says Moved, and
  who shows it has to say so before it is accepted.

  No LCL here: phosphoridetest checks all of it without a window. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs;

const
  { A larger text is data, and not something that the AI should read or write. }
  MostText = 512 * 1024;
  { The name of a program that was never saved. }
  UnnamedProgram = 'program.bas';

type
  { The words are for the AI, and say what to do. }
  EAiDraft = class(Exception);

  { A file of the person that is not of the program: only they can say yes. }
  EAiAsk = class(Exception)
  public
    Path: String;              // as the AI writes it
    constructor Create(const APath: String);
  end;

  TAiSource = record
    Path: String;              // absolute; '' for a program that was never saved
    Text: String;
    { It is of the program, and its text was not taken: too large, or in another
      computer. }
    Unread: Boolean;
  end;
  { The program itself is first. }
  TAiSources = array of TAiSource;

  TAiChange = record
    Path: String;              // as the AI writes it
    FullPath: String;          // '' while the program has no name
    Old, New: String;          // with #10
    Created: Boolean;
    { The person changed the same part after the AI did: accepting loses that. }
    Moved: Boolean;
  end;
  TAiChanges = array of TAiChange;

  { The text of a file as it is now, of its tab or of the disk. False: it is not there. }
  TAiReadFunc = function(const APath: String; out AText: String): Boolean of object;

  TAiDraft = class
  private
    type
      TItem = record
        Full: String;
        Base, Now: String;     // with #10
        Ending: String;
        Exists: Boolean;       // the person has it
        ReadOnly: Boolean;     // out of the root
        Unread: Boolean;
        Moved: Boolean;
        Data: Boolean;         // allowed, and not a text: only copied
      end;
    var
      FRoot: String;           // with the delimiter; '' without a name
      FWide: Boolean;
      FItems: array of TItem;  // the program is the first
      FLock: TCriticalSection;
      FReader: TAiReadFunc;
    function Full(const APath: String): String;
    function Shown(const AFull: String): String;
    function IndexOf(const AFull: String): Integer;
    function Find(const APath: String): Integer;
    function FindAny(const APath: String): Integer;
    procedure Take(AIndex: Integer; const AText: String; var ASaid: String);
    procedure SetRoot(const AFiles: TAiSources);
    procedure MustAsk(const APath: String);
    function FollowIncludes(const AFolder: String; AWrite: Boolean): String;
  public
    { AReader is called by Sync and Permit only, in the thread that calls them. }
    constructor Create(AReader: TAiReadFunc);
    destructor Destroy; override;
    { Takes what changed since the last time. Returns it in words, or ''. }
    function Sync(const AFiles: TAiSources): String;
    { The files, for the AI. }
    function Listing: String;
    function Read(const APath: String): String;
    procedure Write(const APath, AText: String);
    procedure Replace(const APath, AOld, ANew: String);
    { Only one that the person does not have. }
    procedure Remove(const APath: String);
    { The person said yes to what an EAiAsk asked. }
    procedure Permit(const APath: String);
    function Changes: TAiChanges;
    { The change is in the program now, or is not anymore. For these three the path may be
      the whole one too, which is the same when the root moves. }
    procedure Accepted(const APath: String);
    procedure Undone(const APath, AOld: String; ACreated: Boolean);
    procedure Discard(const APath: String);
    { The program was saved for the first time, as AFull. }
    procedure Named(const AFull: String);
    { '' when each `include` leads to a file of the draft; or what is wrong. EAiAsk when
      it leads to another file of the person. }
    function IncludeDefect: String;
    { Writes the files in AFolder, which exists and is empty. }
    procedure Materialize(const AFolder: String);
    { The program, as the AI writes its path. }
    function ProgramPath: String;
    { '' or why the program is only checked. }
    function RunDefect: String;
    { The first thing the program calls that opens a window, or ''. }
    function Windowed: String;
    property Root: String read FRoot;
  end;

{ '' when the assistant may have a file with this path. }
function PathDefect(const APath: String): String;
{ A text of another encoding would go in a request that no service reads. }
function IsUtf8(const AText: String): Boolean;
{ A name of something that is never asked for, read or copied. }
function IsPrivateName(const AName: String): Boolean;
{ Both the changes from ABase to AMine and the ones to ATheirs. False when both changed the
  same part: there, and only there, AMerged has what AMine has. The lines end with #10. }
function MergeTexts(const ABase, AMine, ATheirs: String; out AMerged: String): Boolean;

implementation

uses
  StrUtils, LazFileUtils, LazUTF8, uaidiff, uphosphorlang, uphosphoroutline, uphosphorprogram, utextfile;

const
  TextKinds: array[0..13] of String = ('.bas', '.txt', '.csv', '.tsv', '.json', '.md',
    '.ini', '.html', '.htm', '.css', '.js', '.svg', '.xml', '.sql');
  PrivateKinds: array[0..29] of String = ('.pem', '.key', '.pfx', '.p12', '.p8', '.ppk',
    '.jks', '.keystore', '.kdb', '.kdbx', '.asc', '.gpg', '.pgp', '.cer', '.crt', '.der',
    '.env', '.ovpn', '.rdp', '.db', '.db3', '.sqlite', '.sqlite3', '.s3db', '.mdb',
    '.accdb', '.fdb', '.gdb', '.dbf', '.pst');
  { In the name of what is not a program. }
  PrivateWords: array[0..9] of String = ('password', 'passwd', 'senha', 'secret',
    'credential', 'credencia', 'token', 'apikey', 'api_key', 'api-key');
  { What stands beside a file, with its text or a part of it. A constant with a type: in
    `for S in ['-wal', '-journal']` every text is cut to the size of the first. }
  Besides: array[0..5] of String = ('-wal', '-shm', '-journal', '.bak', '.old', '~');
  MostCopied = 50 * 1024 * 1024;

constructor EAiAsk.Create(const APath: String);
begin
  Path := APath;
  inherited Create(APath + ' is not of the program, and the person did not say that you may have it');
end;

{ ---- names ---- }

function IsText(const AName: String): Boolean;
var
  S: String;
begin
  for S in TextKinds do
    if SameText(ExtractFileExt(AName), S) then
      Exit(True);
  Result := False;
end;

function IsPrivateName(const AName: String): Boolean;
var
  S, Name, Kind: String;
begin
  Result := True;
  Name := LowerCase(AName);
  if (Name = '') or (Name[1] = '.') then
    Exit;
  { The journals of a database stand beside it. }
  for S in Besides do
    if EndsStr(S, Name) and (Length(Name) > Length(S)) then
      Exit(IsPrivateName(Copy(Name, 1, Length(Name) - Length(S))));
  Kind := ExtractFileExt(Name);
  for S in PrivateKinds do
    if Kind = S then
      Exit;
  if StartsStr('id_', Name) and ((Kind = '') or (Kind = '.pub')) then
    Exit;
  if Kind <> '.bas' then
    for S in PrivateWords do
      if Pos(S, Name) > 0 then
        Exit;
  Result := False;
end;

{ Of one part of a path. }
function PartDefect(const APart: String): String;
var
  C: Char;
  Stem: String;
  I: Integer;
begin
  Result := '';
  if Trim(APart) = '' then
    Exit('a name is missing');
  if (APart = '.') or (APart = '..') then
    Exit('it cannot leave the folder of the program');
  for C in APart do
    if (C < #32) or (C in ['\', '/', ':', '*', '?', '"', '<', '>', '|']) then
      Exit('a name cannot have \ / : * ? " < > |');
  if APart[Length(APart)] in ['.', ' '] then
    Exit('a name cannot end with a dot or a space');
  { SECRET~1.TXT is another name that Windows has for a file. }
  I := Pos('~', APart);
  if (I > 0) and (I < Length(APart)) and (APart[I + 1] in ['0'..'9']) then
    Exit('a name cannot have ~ before a number');
  Stem := UpperCase(Copy(APart, 1, Pos('.', APart + '.') - 1));
  if (Stem = 'CON') or (Stem = 'PRN') or (Stem = 'AUX') or (Stem = 'NUL') or
    ((Length(Stem) = 4) and ((Copy(Stem, 1, 3) = 'COM') or (Copy(Stem, 1, 3) = 'LPT')) and
    (Stem[4] in ['1'..'9'])) then
    Result := Stem + ' is a name reserved by Windows';
end;

function PathDefect(const APath: String): String;
var
  Part: String;
begin
  Result := '';
  if APath = '' then
    Exit('give the path of a file, such as program.bas or lib/shapes.bas');
  if Length(APath) > 180 then
    Exit('the path is too long');
  for Part in APath.Split(['/']) do
  begin
    { It also refuses .. and a drive. }
    Result := PartDefect(Part);
    if Result <> '' then
      Exit(APath + ': ' + Result + '. Paths are as in the list of files, with /');
    if IsPrivateName(Part) then
      Exit(APath + ': hidden files, keys, passwords and databases are not available, and the person is not asked for them');
  end;
end;

{ Without `.` and `..`, and with the delimiter of the system. No disk is looked at. }
function Plain(const APath: String): String;
var
  Parts: TStringList;
  S, Head, Part: String;
  I: Integer;
begin
  S := SetDirSeparators(APath);
  Head := '';
  {$IFDEF WINDOWS}
  if Copy(S, 1, 2) = '\\' then
    Head := '\\'
  else if (Length(S) > 2) and (S[2] = ':') and (S[3] = '\') then
    Head := Copy(S, 1, 3)
  else if Copy(S, 1, 1) = '\' then
    Head := '\';
  {$ELSE}
  if Copy(S, 1, 1) = '/' then
    Head := '/';
  {$ENDIF}
  Delete(S, 1, Length(Head));
  Parts := TStringList.Create;
  try
    for Part in S.Split([PathDelim]) do
      if (Part = '..') and (Parts.Count > 0) and (Parts[Parts.Count - 1] <> '..') then
        Parts.Delete(Parts.Count - 1)
      else if (Part = '..') and (Head <> '') then
        Continue
      else if (Part <> '') and (Part <> '.') then
        Parts.Add(Part);
    Result := Head;
    for I := 0 to Parts.Count - 1 do
    begin
      if I > 0 then
        Result := Result + PathDelim;
      Result := Result + Parts[I];
    end;
  finally
    Parts.Free;
  end;
end;

{ AFolder has the delimiter. }
function IsInside(const AFolder, AFull: String): Boolean;
begin
  Result := (Length(AFull) > Length(AFolder)) and
    (CompareFilenames(Copy(AFull, 1, Length(AFolder)), AFolder) = 0);
end;

{ A whole drive, or the home of the person or what holds it. }
function IsWide(const AFolder: String): Boolean;
var
  Home: String;
begin
  Home := IncludeTrailingPathDelimiter(Plain(GetUserDir));
  Result := (AFolder = '') or (AFolder = PathDelim) or
    (CompareFilenames(AFolder, Home) = 0) or IsInside(AFolder, Home);
  {$IFDEF WINDOWS}
  { C:\ and \\server\share\ }
  if (Length(AFolder) = 3) and (AFolder[2] = ':') then
    Result := True;
  if (Copy(AFolder, 1, 2) = '\\') and (Length(AFolder) - Length(StringReplace(AFolder, '\', '', [rfReplaceAll])) <= 4) then
    Result := True;
  {$ENDIF}
end;

{ ---- texts ---- }

function OneEnding(const AText: String): String;
begin
  Result := StringReplace(StringReplace(AText, #13#10, #10, [rfReplaceAll]), #13, #10,
    [rfReplaceAll]);
end;

function LooksBinary(const AText: String): Boolean;
begin
  Result := Pos(#0, AText) > 0;
end;

function IsUtf8(const AText: String): Boolean;
begin
  Result := (AText = '') or (FindInvalidUTF8Codepoint(PChar(AText), Length(AText)) < 0);
end;

function MergeTexts(const ABase, AMine, ATheirs: String; out AMerged: String): Boolean;
var
  B, M, T, L: TStringArray;
  Mine, Theirs: TDiffParts;
  N, At, First, Last, I, K, IFrom, KFrom: Integer;
  Ours, Other: String;

  procedure Put(const ALine: String);
  begin
    if N = Length(L) then
      SetLength(L, N * 2 + 64);
    L[N] := ALine;
    Inc(N);
  end;

  { The lines First..Last - 1 of the base, as the changes AFrom..ATill - 1 leave them. }
  procedure Side(const AParts: TDiffParts; const ANew: TStringArray; AFrom, ATill: Integer);
  var
    P, Q, X: Integer;
  begin
    X := First;
    for P := AFrom to ATill - 1 do
    begin
      for Q := X to AParts[P].OldFirst - 1 do
        Put(B[Q]);
      for Q := AParts[P].NewFirst to AParts[P].NewFirst + AParts[P].NewCount - 1 do
        Put(ANew[Q]);
      X := AParts[P].OldFirst + AParts[P].OldCount;
    end;
    for Q := X to Last - 1 do
      Put(B[Q]);
  end;

  function Taken(AFrom: Integer): String;
  var
    Q: Integer;
  begin
    Result := '';
    for Q := AFrom to N - 1 do
      Result := Result + L[Q] + #10;
  end;

  { Takes in the next change when it touches what is there: a line that nobody changed has
    to be between the two. }
  function Grow(const AParts: TDiffParts; var AIndex: Integer): Boolean;
  begin
    Result := (AIndex < Length(AParts)) and (AParts[AIndex].OldFirst <= Last);
    if not Result then
      Exit;
    if AParts[AIndex].OldFirst + AParts[AIndex].OldCount > Last then
      Last := AParts[AIndex].OldFirst + AParts[AIndex].OldCount;
    Inc(AIndex);
  end;

var
  Was: Integer;
begin
  Result := True;
  AMerged := AMine;
  if (ATheirs = ABase) or (ATheirs = AMine) then
    Exit;
  if AMine = ABase then
  begin
    AMerged := ATheirs;
    Exit;
  end;
  B := ABase.Split([#10]);
  M := AMine.Split([#10]);
  T := ATheirs.Split([#10]);
  Mine := DiffOf(B, M);
  Theirs := DiffOf(B, T);
  L := nil;
  N := 0;
  At := 0;
  I := 0;
  K := 0;
  while (I < Length(Mine)) or (K < Length(Theirs)) do
  begin
    if (K >= Length(Theirs)) or
      ((I < Length(Mine)) and (Mine[I].OldFirst <= Theirs[K].OldFirst)) then
      First := Mine[I].OldFirst
    else
      First := Theirs[K].OldFirst;
    Last := First;
    IFrom := I;
    KFrom := K;
    while Grow(Mine, I) or Grow(Theirs, K) do ;
    for Was := At to First - 1 do
      Put(B[Was]);
    At := Last;
    Was := N;
    if I = IFrom then
      Side(Theirs, T, KFrom, K)
    else if K = KFrom then
      Side(Mine, M, IFrom, I)
    else
    begin
      Side(Theirs, T, KFrom, K);
      Other := Taken(Was);
      N := Was;
      Side(Mine, M, IFrom, I);
      Ours := Taken(Was);
      Result := Result and (Ours = Other);
    end;
  end;
  for Was := At to High(B) do
    Put(B[Was]);
  SetLength(L, N);
  AMerged := String.Join(#10, L);
end;

{ ---- the draft ---- }

constructor TAiDraft.Create(AReader: TAiReadFunc);
begin
  inherited Create;
  FReader := AReader;
  FLock := TCriticalSection.Create;
end;

destructor TAiDraft.Destroy;
begin
  FLock.Free;
  inherited Destroy;
end;

function TAiDraft.Full(const APath: String): String;
begin
  Result := FRoot + SetDirSeparators(APath);
end;

function TAiDraft.Shown(const AFull: String): String;
begin
  Result := AFull;
  if (FRoot <> '') and IsInside(FRoot, AFull) then
    Delete(Result, 1, Length(FRoot));
  Result := StringReplace(Result, PathDelim, '/', [rfReplaceAll]);
end;

function TAiDraft.IndexOf(const AFull: String): Integer;
begin
  for Result := 0 to High(FItems) do
    if CompareFilenames(FItems[Result].Full, AFull) = 0 then
      Exit;
  Result := -1;
end;

{ By the name the AI was given, which of a file out of the root is the whole path. }
function TAiDraft.Find(const APath: String): Integer;
begin
  for Result := 0 to High(FItems) do
    if CompareFilenames(Shown(FItems[Result].Full), APath) = 0 then
      Exit;
  Result := -1;
end;

function TAiDraft.FindAny(const APath: String): Integer;
begin
  Result := Find(APath);
  if (Result < 0) and FilenameIsAbsolute(APath) then
    Result := IndexOf(Plain(APath));
end;

procedure TAiDraft.SetRoot(const AFiles: TAiSources);
var
  Folder, Mine: String;
  I: Integer;
begin
  FWide := False;
  if AFiles[0].Path = '' then
  begin
    FRoot := '';
    Exit;
  end;
  Mine := ExtractFilePath(Plain(AFiles[0].Path));
  Folder := Mine;
  for I := 1 to High(AFiles) do
    while (Folder <> '') and not IsInside(Folder, Plain(AFiles[I].Path)) do
      if ExtractFilePath(ExcludeTrailingPathDelimiter(Folder)) = Folder then
        Folder := ''
      else
        Folder := ExtractFilePath(ExcludeTrailingPathDelimiter(Folder));
  FWide := IsWide(Folder);
  if FWide then
    Folder := Mine;
  FRoot := Folder;
end;

{ The text of the person is AText now. }
procedure TAiDraft.Take(AIndex: Integer; const AText: String; var ASaid: String);
var
  Text, Both, Name: String;
begin
  Text := OneEnding(AText);
  Name := Shown(FItems[AIndex].Full);
  FItems[AIndex].Ending := DetectShape(AText).Ending;
  if not FItems[AIndex].Exists then
  begin
    { Both made it. }
    FItems[AIndex].Exists := True;
    FItems[AIndex].Base := Text;
    FItems[AIndex].Moved := Text <> FItems[AIndex].Now;
    if FItems[AIndex].Moved then
      ASaid := ASaid + '- ' + Name + ' was also made by the person, with another text'#10;
  end
  else if FItems[AIndex].Base <> Text then
  begin
    if FItems[AIndex].Now = FItems[AIndex].Base then
    begin
      FItems[AIndex].Now := Text;
      ASaid := ASaid + '- ' + Name + ' was changed by the person'#10;
    end
    else if MergeTexts(FItems[AIndex].Base, FItems[AIndex].Now, Text, Both) then
    begin
      if Both <> FItems[AIndex].Now then
        ASaid := ASaid + '- ' + Name + ' was changed by the person too, in another part. Your version has both changes now'#10;
      FItems[AIndex].Now := Both;
    end
    else
    begin
      FItems[AIndex].Moved := True;
      FItems[AIndex].Now := Both;
      ASaid := ASaid + '- ' + Name + ' was changed by the person in the same part that you changed, and your version does not have what they wrote there'#10;
    end;
    FItems[AIndex].Base := Text;
  end;
  if FItems[AIndex].Now = FItems[AIndex].Base then
    FItems[AIndex].Moved := False;
end;

function TAiDraft.Sync(const AFiles: TAiSources): String;
var
  I, K: Integer;
  Path, Text, Was: String;
  Fresh: Boolean;
  Known: array of Boolean;
  T: TItem;
begin
  Result := '';
  if AFiles = nil then
    Exit;
  FLock.Enter;
  try
    Was := FRoot;
    SetRoot(AFiles);
    if (Was <> '') and (CompareFilenames(Was, FRoot) <> 0) then
      Result := '- the paths begin at another folder now, because of what the program includes. See the list'#10;
    Known := nil;
    SetLength(Known, Length(FItems));
    for I := 0 to High(AFiles) do
    begin
      Path := Plain(AFiles[I].Path);
      if AFiles[I].Path = '' then
        Path := UnnamedProgram;
      K := IndexOf(Path);
      Fresh := K < 0;
      if Fresh then
      begin
        K := Length(FItems);
        SetLength(FItems, K + 1);
        SetLength(Known, K + 1);
        FItems[K] := Default(TItem);
        FItems[K].Full := Path;
        FItems[K].Exists := True;
        if I > 0 then
          Result := Result + '- ' + Shown(Path) + ' is of the program now'#10;
      end;
      Known[K] := True;
      FItems[K].ReadOnly := (FRoot <> '') and not IsInside(FRoot, Path);
      { What has a private name is of the program, and still its text is not taken. }
      FItems[K].Unread := AFiles[I].Unread or (Length(AFiles[I].Text) > MostText) or
        LooksBinary(AFiles[I].Text) or not IsUtf8(AFiles[I].Text) or ((I > 0) and IsPrivateName(ExtractFileName(Path)));
      if FItems[K].Unread then
        FItems[K].ReadOnly := True
      else if Fresh then
      begin
        FItems[K].Base := OneEnding(AFiles[I].Text);
        FItems[K].Now := FItems[K].Base;
        FItems[K].Ending := DetectShape(AFiles[I].Text).Ending;
      end
      else
        Take(K, AFiles[I].Text, Result);
      if (I = 0) and (K > 0) then
      begin
        T := FItems[K];
        System.Delete(FItems, K, 1);
        System.Delete(Known, K, 1);
        Insert(T, FItems, 0);
        Insert(True, Known, 0);
      end;
    end;

    { What the AI knows and is not of the program: its own, and what was allowed. }
    for I := High(FItems) downto 0 do
      if Known[I] or not FItems[I].Exists then
        Continue
      else if FItems[I].Data then
      begin
        if not FileExistsUTF8(FItems[I].Full) then
        begin
          Result := Result + '- ' + Shown(FItems[I].Full) + ' is not there anymore'#10;
          System.Delete(FItems, I, 1);
        end;
      end
      else if FItems[I].Unread or FItems[I].ReadOnly then
        System.Delete(FItems, I, 1)
      else if FReader(FItems[I].Full, Text) then
        Take(I, Text, Result)
      else
      begin
        Result := Result + '- ' + Shown(FItems[I].Full) + ' was deleted by the person'#10;
        if FItems[I].Now = FItems[I].Base then
          System.Delete(FItems, I, 1)
        else
          FItems[I].Exists := False;
      end;
  finally
    FLock.Leave;
  end;
end;

function TAiDraft.Listing: String;
var
  I: Integer;
begin
  Result := '';
  FLock.Enter;
  try
    for I := 0 to High(FItems) do
    begin
      Result := Result + Shown(FItems[I].Full);
      if FItems[I].Unread then
        Result := Result + ' (included; its text is not available)'
      else if FItems[I].Data then
        Result := Result + ' (not a text)'
      else
      begin
        Result := Result + Format(' (%d bytes', [Length(FItems[I].Now)]);
        if I = 0 then
          Result := Result + ', the program';
        if FItems[I].ReadOnly then
          Result := Result + ', only to read';
        Result := Result + ')';
      end;
      Result := Result + #10;
    end;
  finally
    FLock.Leave;
  end;
end;

{ APath has no defect and is not in the draft: does the person have such a file? A link
  leads somewhere that its name does not say, so the person is not asked about one. }
procedure TAiDraft.MustAsk(const APath: String);
var
  Part, Name: String;
begin
  if FRoot = '' then
    Exit;
  Name := ExcludeTrailingPathDelimiter(FRoot);
  for Part in APath.Split(['/']) do
  begin
    Name := Name + PathDelim + Part;
    if FileIsSymlink(Name) then
      raise EAiDraft.Create(APath + ': it leads out of the folder of the program');
  end;
  if FileExists(Name) then
    raise EAiAsk.Create(APath);
end;

function TAiDraft.Read(const APath: String): String;
var
  I: Integer;
begin
  FLock.Enter;
  try
    I := Find(APath);
    if I < 0 then
    begin
      Result := PathDefect(APath);
      if Result <> '' then
        raise EAiDraft.Create(Result);
      MustAsk(APath);
      raise EAiDraft.Create(APath + ' does not exist. The files are:'#10 + Listing);
    end;
    if FItems[I].Unread then
      raise EAiDraft.Create(APath + ' is included by the program, and its text is not available');
    if FItems[I].Data then
      raise EAiDraft.Create(APath + ' is not a text in UTF-8. The program can open it when it runs');
    Result := FItems[I].Now;
  finally
    FLock.Leave;
  end;
end;

procedure TAiDraft.Write(const APath, AText: String);
var
  Defect: String;
  I: Integer;
begin
  if Length(AText) > MostText then
    raise EAiDraft.CreateFmt('%s: a file can have up to %d KB. Divide it', [APath, MostText div 1024]);
  if LooksBinary(AText) then
    raise EAiDraft.Create(APath + ': a text cannot have the character 0');
  FLock.Enter;
  try
    I := Find(APath);
    if I < 0 then
    begin
      Defect := PathDefect(APath);
      if Defect <> '' then
        raise EAiDraft.Create(Defect);
      if not IsText(APath) then
        raise EAiDraft.Create(APath + ': only text files can be written: ' + String.Join(' ', TextKinds));
      { A folder cannot have the name of a file, nor the other way around. }
      for I := 0 to High(FItems) do
        if AnsiStartsText(APath + '/', Shown(FItems[I].Full)) or
          AnsiStartsText(Shown(FItems[I].Full) + '/', APath) then
          raise EAiDraft.CreateFmt('%s: %s already exists', [APath, Shown(FItems[I].Full)]);
      if (FRoot <> '') and DirectoryExists(Full(APath)) then
        raise EAiDraft.Create(APath + ' is a folder');
      MustAsk(APath);
      I := Length(FItems);
      SetLength(FItems, I + 1);
      FItems[I] := Default(TItem);
      FItems[I].Full := Full(APath);
      FItems[I].Ending := LineEnding;
    end;
    if FItems[I].ReadOnly or FItems[I].Data then
      raise EAiDraft.Create(APath + ' cannot be changed. Use another name');
    FItems[I].Now := OneEnding(AText);
  finally
    FLock.Leave;
  end;
end;

procedure TAiDraft.Replace(const APath, AOld, ANew: String);
var
  Text, Was: String;
  At: Integer;
begin
  Text := Read(APath);
  Was := OneEnding(AOld);
  if Was = '' then
    raise EAiDraft.Create('old_text is empty. To write a whole file use write_file');
  At := Pos(Was, Text);
  if At = 0 then
    raise EAiDraft.Create('old_text is not in ' + APath + '. Read the file again and copy the text as it is there, with its spaces');
  if PosEx(Was, Text, At + 1) > 0 then
    raise EAiDraft.Create('old_text is in more than one place of ' + APath + '. Include more lines around it, so that it is in only one');
  Write(APath, Copy(Text, 1, At - 1) + ANew + Copy(Text, At + Length(Was), MaxInt));
end;

procedure TAiDraft.Remove(const APath: String);
var
  I: Integer;
begin
  FLock.Enter;
  try
    I := Find(APath);
    if I < 0 then
      raise EAiDraft.Create(APath + ' does not exist');
    if FItems[I].Exists then
      raise EAiDraft.Create(APath + ' is of the person, and only the person can delete it. Tell them if it is not needed anymore');
    System.Delete(FItems, I, 1);
  finally
    FLock.Leave;
  end;
end;

procedure TAiDraft.Permit(const APath: String);
var
  T: TItem;
  Text: String;
begin
  if PathDefect(APath) <> '' then
    Exit;
  FLock.Enter;
  try
    if (Find(APath) >= 0) or not FReader(Full(APath), Text) then
      Exit;
    T := Default(TItem);
    T.Full := Full(APath);
    T.Exists := True;
    T.Data := LooksBinary(Text) or (Length(Text) > MostText) or not IsUtf8(Text);
    if not T.Data then
    begin
      T.Base := OneEnding(Text);
      T.Now := T.Base;
      T.Ending := DetectShape(Text).Ending;
    end;
    Insert(T, FItems, Length(FItems));
  finally
    FLock.Leave;
  end;
end;

function TAiDraft.Changes: TAiChanges;
var
  I, N: Integer;
begin
  Result := nil;
  FLock.Enter;
  try
    SetLength(Result, Length(FItems));
    N := 0;
    for I := 0 to High(FItems) do
      if not FItems[I].Exists or (FItems[I].Now <> FItems[I].Base) then
      begin
        Result[N].Path := Shown(FItems[I].Full);
        if FRoot <> '' then
          Result[N].FullPath := FItems[I].Full;
        Result[N].New := FItems[I].Now;
        Result[N].Created := not FItems[I].Exists;
        Result[N].Moved := FItems[I].Moved;
        if FItems[I].Exists then
          Result[N].Old := FItems[I].Base;
        Inc(N);
      end;
    SetLength(Result, N);
  finally
    FLock.Leave;
  end;
end;

procedure TAiDraft.Accepted(const APath: String);
var
  I: Integer;
begin
  FLock.Enter;
  try
    I := FindAny(APath);
    if I < 0 then
      Exit;
    FItems[I].Exists := True;
    FItems[I].Base := FItems[I].Now;
    FItems[I].Moved := False;
  finally
    FLock.Leave;
  end;
end;

procedure TAiDraft.Undone(const APath, AOld: String; ACreated: Boolean);
var
  I: Integer;
begin
  FLock.Enter;
  try
    I := FindAny(APath);
    if I < 0 then
      Exit;
    FItems[I].Exists := not ACreated;
    FItems[I].Base := OneEnding(AOld);
  finally
    FLock.Leave;
  end;
end;

procedure TAiDraft.Discard(const APath: String);
var
  I: Integer;
begin
  FLock.Enter;
  try
    I := FindAny(APath);
    if I < 0 then
      Exit;
    FItems[I].Moved := False;
    if FItems[I].Exists then
      FItems[I].Now := FItems[I].Base
    else
      System.Delete(FItems, I, 1);
  finally
    FLock.Leave;
  end;
end;

procedure TAiDraft.Named(const AFull: String);
var
  I: Integer;
begin
  FLock.Enter;
  try
    if (FRoot <> '') or (FItems = nil) then
      Exit;
    FRoot := ExtractFilePath(Plain(AFull));
    FWide := IsWide(FRoot);
    FItems[0].Full := Plain(AFull);
    for I := 1 to High(FItems) do
      FItems[I].Full := FRoot + FItems[I].Full;
  finally
    FLock.Leave;
  end;
end;

{ Goes through what the compiler would read, from the program on. AWrite: writes each file
  of the draft in AFolder, with the includes that lead out of it as whole paths. }
function TAiDraft.FollowIncludes(const AFolder: String; AWrite: Boolean): String;
var
  Seen: array of Boolean;
  Queue: array of Integer;
  Lines: TStringList;
  Incs: TIncludeLines;
  I, K, At: Integer;
  Name, Target, S: String;
begin
  Result := '';
  if FItems = nil then
    Exit;
  Seen := nil;
  SetLength(Seen, Length(FItems));
  Queue := nil;
  Insert(0, Queue, 0);
  Seen[0] := True;
  Lines := TStringList.Create;
  try
    while Queue <> nil do
    begin
      At := Queue[0];
      System.Delete(Queue, 0, 1);
      if FItems[At].Unread or FItems[At].Data then
        Continue;
      SplitLines(FItems[At].Now, Lines);
      Incs := ScanIncludes(Lines);
      for I := High(Incs) downto 0 do
      begin
        Name := Incs[I].Name;
        Target := IncludedPath(FItems[At].Full, Name);
        if Target <> '' then
          Target := Plain(Target);
        K := -1;
        if Target <> '' then
          K := IndexOf(Target);
        if K < 0 then
        begin
          if AWrite then
            Continue;
          S := Format('%s:%d: include "%s": ', [Shown(FItems[At].Full), Incs[I].Line, Name]);
          if (Target = '') or ((FRoot <> '') and not IsInside(FRoot, Target)) or
            ((FRoot = '') and (PathDefect(Shown(Target)) <> '')) then
            Exit(S + 'the file is not in the folder of the program');
          if PathDefect(Shown(Target)) <> '' then
            Exit(S + PathDefect(Shown(Target)));
          MustAsk(Shown(Target));
          Exit(S + 'the file does not exist');
        end;
        if AWrite then
        begin
          { `include "C:/lib/x.bas"` would read the file of the person and not the one of
            the draft; and what is out of the root is not in the copy. }
          S := '';
          if FItems[K].ReadOnly then
            S := FItems[K].Full
          else if CompareFilenames(Plain(Name), FItems[K].Full) = 0 then
            S := AFolder + SetDirSeparators(Shown(FItems[K].Full));
          if (S <> '') and (FRoot <> '') then
          begin
            S := StringReplace(S, '\', '/', [rfReplaceAll]);
            Name := Lines[Incs[I].Line - 1];
            Lines[Incs[I].Line - 1] := Copy(Name, 1, Incs[I].Column - 1) + '"' + S + '"' +
              Copy(Name, Incs[I].Column + Incs[I].Size, MaxInt);
          end;
        end;
        if not Seen[K] then
        begin
          Seen[K] := True;
          Insert(K, Queue, Length(Queue));
        end;
      end;
      if AWrite and not FItems[At].ReadOnly then
      begin
        Name := AFolder + SetDirSeparators(Shown(FItems[At].Full));
        ForceDirectories(ExtractFilePath(Name));
        S := '';
        for I := 0 to Lines.Count - 1 do
          S := S + Lines[I] + FItems[At].Ending;
        WriteWholeFile(Name, S);
      end;
    end;
    if AWrite then
      { The data, and what nothing includes yet. }
      for I := 0 to High(FItems) do
        if not Seen[I] and not FItems[I].ReadOnly then
        begin
          Name := AFolder + SetDirSeparators(Shown(FItems[I].Full));
          ForceDirectories(ExtractFilePath(Name));
          if not FItems[I].Data then
            WriteWholeFile(Name, StringReplace(FItems[I].Now, #10, FItems[I].Ending, [rfReplaceAll]))
          else if FileSizeUtf8(FItems[I].Full) <= MostCopied then
            WriteWholeFile(Name, ReadWholeFile(FItems[I].Full));
        end;
  finally
    Lines.Free;
  end;
end;

function TAiDraft.IncludeDefect: String;
begin
  FLock.Enter;
  try
    Result := FollowIncludes('', False);
  finally
    FLock.Leave;
  end;
end;

procedure TAiDraft.Materialize(const AFolder: String);
begin
  FLock.Enter;
  try
    FollowIncludes(IncludeTrailingPathDelimiter(AFolder), True);
  finally
    FLock.Leave;
  end;
end;

function TAiDraft.ProgramPath: String;
begin
  Result := '';
  FLock.Enter;
  try
    if FItems <> nil then
      Result := Shown(FItems[0].Full);
  finally
    FLock.Leave;
  end;
end;

function TAiDraft.RunDefect: String;
var
  I: Integer;
begin
  Result := '';
  FLock.Enter;
  try
    if FWide then
      Exit('the program is in the main folder of the person or of a drive, so it can be checked and not run. Tell them that in a folder of its own it can run');
    for I := 0 to High(FItems) do
      if (FItems[I].ReadOnly or FItems[I].Unread) and not FItems[I].Data then
        Exit('the program includes ' + Shown(FItems[I].Full) + ', which cannot be copied, so it can be checked and not run');
  finally
    FLock.Leave;
  end;
end;

function TAiDraft.Windowed: String;
const
  Letters = ['a'..'z', 'A'..'Z', '_'];
  Suffixes = ['$', '%', '@', '?'];
var
  I, P, Start: Integer;
  S, Word: String;
  Tier: TPhosphorTier;

  { `image@` alone may be a variable of the person. }
  function IsCall: Boolean;
  var
    K: Integer;
  begin
    K := P;
    while (K <= Length(S)) and (S[K] in [' ', #9]) do
      Inc(K);
    Result := (Pos('_', Word) > 0) or ((K <= Length(S)) and (S[K] = '('));
  end;

begin
  Result := '';
  FLock.Enter;
  try
    for I := 0 to High(FItems) do
    begin
      if FItems[I].Unread or FItems[I].Data or
        not SameText(ExtractFileExt(FItems[I].Full), '.bas') then
        Continue;
      S := FItems[I].Now + #10;
      P := 1;
      while P <= Length(S) do
        if S[P] = '"' then
        begin
          Inc(P);
          while (P <= Length(S)) and not (S[P] in ['"', #10]) do
          begin
            if S[P] = '\' then
              Inc(P);
            Inc(P);
          end;
          Inc(P);
        end
        else if S[P] = '''' then
          while (P <= Length(S)) and (S[P] <> #10) do
            Inc(P)
        else if S[P] in Letters then
        begin
          Start := P;
          while (P <= Length(S)) and (S[P] in Letters + ['0'..'9']) do
            Inc(P);
          if (P <= Length(S)) and (S[P] in Suffixes) then
            Inc(P);
          Word := LowerCase(Copy(S, Start, P - Start));
          if Word = 'rem' then
            while (P <= Length(S)) and (S[P] <> #10) do
              Inc(P)
          else if (Word = 'game_open@') or
            (PhosphorBuiltinTier(Word, Tier) and (Tier = ptGui) and IsCall()) then
            Exit(Word);
        end
        else
          Inc(P);
    end;
  finally
    FLock.Leave;
  end;
end;

end.
