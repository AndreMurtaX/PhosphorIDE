unit uairun;

{ FROM THE ASSISTANT OF OCTAFLEX STUDIO, by the same author, and changed.

  A program that the AI wrote runs in a copy, and nobody read it before. So it is kept in
  by two fences, and each would do alone for what it covers:

  - The host's own: --sandbox, for every path the program names, --no-network and
    --no-clipboard.
  - The system's: it writes only in the folder of the copy. On Windows, a process of low
    integrity in a job, which also has a limit of memory and takes with it whatever the
    program starts; on Linux, Landlock; on macOS, sandbox-exec, which stops the network
    too. A system that cannot do it does not run the program.

  It sees none of the variables of the person, only the few that a program needs, so a key
  in one of them is not there to be printed.

  IT ALWAYS ENDS: at a time, at an amount of output, or when Stop is called from another
  thread. What waits for input gets what was given and then the end of it.

  A PROGRAM WITH A WINDOW IS LOOKED AT: `phosphor look` runs it unseen, does the steps and
  saves pictures in the folder of the copy. The job may not make a desktop on Windows, so
  the one where the window opens is made here, and it ends with the run. On Linux the
  program has to be told of the display, which the fence of the system does not cover: X11
  has none between its windows. What stands there is the host: a program has no function that
  reads the screen or the keyboard of another, and in a look the clipboard is one of its own.

  THE CLIPBOARD OF THE PERSON IS NOT FOR IT, and here the fence of the system is not enough:
  a job of Windows with every limit keeps a program from reading it and not from erasing it.
  Until 2026-12-30 nothing else did, and on macOS it could be read too.

  THIS BLOCKS, and it is called from the thread of the assistant and never from the one of
  the window. That is the third way to the host, beside TPhosphorRunner and RunAndCapture:
  those two start the program of the person, or ask the host about itself, and none can
  confine a child. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs;

type
  { The words are for the AI. }
  EAiRun = class(Exception);

  TRunEnd = (reDone, reTooLong, reTooMuch, reStopped);

  TRunRequest = record
    Host: String;              // the phosphor
    Folder: String;            // of NewCopy
    ProgramPath: String;       // from CopyOf(Folder), with /
    CheckOnly: Boolean;
    Steps: String;             // of `phosphor look`; '' for a plain run
    Input: String;
    Network: Boolean;
    Seconds: Integer;
  end;

  TAiRunner = class
  private
    FLock: TCriticalSection;
    FJob: PtrUInt;
    FStopped: Boolean;
    function RunIt(const AWhat: TRunRequest; const AArgs: array of String;
      out ACode: Integer; out ASaid: String): TRunEnd;
  public
    constructor Create;
    destructor Destroy; override;
    { ACode is of the program, and only when it ended by itself. ASaid is both of its
      outputs, without the folder of the copy in the names of files. }
    function Run(const AWhat: TRunRequest; out ACode: Integer; out ASaid: String): TRunEnd;
    { From any thread: what is running ends at once, and nothing else starts. }
    procedure Stop;
    procedure Ready;
    property Stopped: Boolean read FStopped;
  end;

{ A new folder in AWhere, for one copy. The program and its files go in CopyOf it. }
function NewCopy(const AWhere: String): String;
function CopyOf(const AFolder: String): String;
procedure RemoveCopy(const AFolder: String);
{ The files of the pictures of the last look, in order. }
function PicturesOf(const AFolder: String): TStringArray;
{ The ones of an editor that is not running anymore. }
procedure CleanCopies(const AWhere: String);

implementation

uses
  {$IFDEF WINDOWS}Windows,{$ELSE}BaseUnix, Process,{$IFDEF LINUX}Syscall,{$ENDIF}{$ENDIF}
  LazUTF8;

const
  { What is told to the AI, and how much is taken before the program is stopped. }
  MostSaid = 12000;
  MostTaken = 1024 * 1024;
  LookEnds = 5;
  MostMemory = 1536 * 1024 * 1024;
  { faSymLink, which the compiler warns of; on Windows it is any reparse point. }
  Link = $400;

var
  Copies: Integer = 0;

{ ---- folders ---- }

{ A link inside is removed, and what it leads to stays. }
procedure RemoveTree(const AFolder: String);
var
  S: TSearchRec;
  Name: String;
begin
  if SysUtils.FindFirst(AFolder + PathDelim + '*', faAnyFile or Link, S) = 0 then
    try
      repeat
        if (S.Name = '.') or (S.Name = '..') then
          Continue;
        Name := AFolder + PathDelim + S.Name;
        if (S.Attr and faDirectory) = 0 then
        begin
          FileSetAttr(Name, faArchive);
          SysUtils.DeleteFile(Name);
        end
        else if (S.Attr and Link) <> 0 then
          SysUtils.RemoveDir(Name)
        else
          RemoveTree(Name);
      until SysUtils.FindNext(S) <> 0;
    finally
      SysUtils.FindClose(S);
    end;
  SysUtils.RemoveDir(AFolder);
end;

procedure RemoveCopy(const AFolder: String);
begin
  { Only what NewCopy made. }
  if Pos('copy-', ExtractFileName(ExcludeTrailingPathDelimiter(AFolder))) = 1 then
    RemoveTree(ExcludeTrailingPathDelimiter(AFolder));
end;

procedure CleanCopies(const AWhere: String);
var
  S: TSearchRec;
  Alive: Boolean;
  Parts: TStringArray;
  {$IFDEF WINDOWS}
  H: THandle;
  {$ENDIF}
begin
  if SysUtils.FindFirst(IncludeTrailingPathDelimiter(AWhere) + 'copy-*', faDirectory, S) <> 0 then
    Exit;
  try
    repeat
      Parts := String(S.Name).Split(['-']);
      if (Length(Parts) <> 3) or ((S.Attr and faDirectory) = 0) then
        Continue;
      Alive := False;
      {$IFDEF WINDOWS}
      H := OpenProcess(SYNCHRONIZE, False, StrToDWordDef(Parts[1], 0));
      if H <> 0 then
      begin
        Alive := WaitForSingleObject(H, 0) = WAIT_TIMEOUT;
        CloseHandle(H);
      end;
      {$ELSE}
      Alive := fpKill(StrToIntDef(Parts[1], MaxInt), 0) = 0;
      {$ENDIF}
      if not Alive then
        RemoveTree(IncludeTrailingPathDelimiter(AWhere) + S.Name);
    until SysUtils.FindNext(S) <> 0;
  finally
    SysUtils.FindClose(S);
  end;
end;

procedure MakeFolder(const AFolder: String); forward;

function NewCopy(const AWhere: String): String;
begin
  Result := IncludeTrailingPathDelimiter(AWhere) +
    Format('copy-%d-%d', [PtrUInt(GetProcessID), InterlockedIncrement(Copies)]);
  if not ForceDirectories(AWhere) then
    raise EAiRun.Create('Could not make a copy of the program: ' + AWhere);
  { Of another editor that had this number. }
  if DirectoryExists(Result) then
    RemoveTree(Result);
  MakeFolder(Result);
  Result := Result + PathDelim;
  ForceDirectories(Result + 'app');
  ForceDirectories(Result + 'temp');
end;

function CopyOf(const AFolder: String): String;
begin
  Result := AFolder + 'app' + PathDelim;
end;

function LookOf(const AFolder: String): String;
begin
  Result := AFolder + 'temp' + PathDelim + 'look';
end;

function PicturesOf(const AFolder: String): TStringArray;
var
  Name: String;
begin
  Result := nil;
  repeat
    Name := LookOf(AFolder) + PathDelim + IntToStr(Length(Result) + 1) + '.png';
    if not FileExists(Name) then
      Break;
    Insert(Name, Result, Length(Result));
  until False;
end;

{ ---- what the program sees around it ---- }

procedure Surroundings(const ATemp: String; ALook: Boolean; AList: TStrings);
const
  Kept: array[0..{$IFDEF WINDOWS}9{$ELSE}4{$ENDIF}] of String =
    {$IFDEF WINDOWS}
    ('SYSTEMROOT', 'SYSTEMDRIVE', 'WINDIR', 'COMSPEC', 'PATH', 'PATHEXT', 'OS',
     'NUMBER_OF_PROCESSORS', 'PROCESSOR_ARCHITECTURE', 'TZ');
    {$ELSE}
    ('PATH', 'LANG', 'TZ', 'TERM', 'LD_LIBRARY_PATH');
    {$ENDIF}
  Folders: array[0..{$IFDEF WINDOWS}4{$ELSE}1{$ENDIF}] of String =
    {$IFDEF WINDOWS}
    ('TEMP', 'TMP', 'USERPROFILE', 'APPDATA', 'LOCALAPPDATA');
    {$ELSE}
    ('TMPDIR', 'HOME');
    {$ENDIF}
var
  I: Integer;
  S, Name, K: String;
begin
  for I := 1 to GetEnvironmentVariableCount do
  begin
    S := GetEnvironmentString(I);
    Name := UpperCase(Copy(S, 1, Pos('=', S + '=') - 1));
    for K in Kept do
      if Name = K then
        AList.Add(S);
    if Pos('LC_', Name) = 1 then
      AList.Add(S);
  end;
  for K in Folders do
    AList.Add(K + '=' + ATemp);
  {$IFDEF LINUX}
  if not ALook then
    Exit;
  AList.Add('DISPLAY=' + GetEnvironmentVariable('DISPLAY'));
  { Where X11 looks for it when no variable says, and HOME is another one there. }
  S := GetEnvironmentVariable('XAUTHORITY');
  if S = '' then
    S := GetEnvironmentVariable('HOME') + '/.Xauthority';
  AList.Add('XAUTHORITY=' + S);
  {$ELSE}
  if ALook then ;
  {$ENDIF}
end;

{$IFDEF WINDOWS}

type
  TMandatoryLabel = record
    Sid: Pointer;
    Attributes: DWORD;
  end;
  TJobLimits = record
    ProcessTime, JobTime: Int64;
    Flags: DWORD;
    LeastSet, MostSet: PtrUInt;
    Processes: DWORD;
    Affinity: PtrUInt;
    Priority, Scheduling: DWORD;
    Counters: array[0..5] of QWord;
    ProcessMemory, JobMemory, PeakProcess, PeakJob: PtrUInt;
  end;

const
  LowLevel = 'S-1-16-4096';
  { What is made inside is low too, so that the program writes in it. }
  LowFolder = 'S:(ML;OICI;NW;;;LW)';
  LowDesktop = 'S:(ML;;NW;;;LW)';
  Integrity = 25;              // TokenIntegrityLevel
  UiLimits = 4;
  { The clipboard, the windows of others, the settings, the desktop, and to end the
    session. }
  EveryUiLimit = $FF;
  ExtendedLimits = 9;
  KillOnClose = $2000;
  LimitProcesses = 8;
  LimitMemory = $200;
  UnicodeVariables = $400;
  NoConsole = $08000000;

function DuplicateTokenEx(Token: THandle; Access: DWORD; Security: Pointer; Level, Kind: Integer; out Copy_: THandle): BOOL; stdcall; external 'advapi32.dll';
function SetTokenInformation(Token: THandle; Which: Integer; Data: Pointer; Size: DWORD): BOOL; stdcall; external 'advapi32.dll';
function ConvertStringSidToSidW(Text: PWideChar; out Sid: Pointer): BOOL; stdcall; external 'advapi32.dll';
function ConvertStringSecurityDescriptorToSecurityDescriptorW(Text: PWideChar; Revision: DWORD; out D: Pointer; Size: Pointer): BOOL; stdcall; external 'advapi32.dll';
function CreateProcessAsUserW(Token: THandle; Name, Line: PWideChar; P, T: Pointer; Inherit: BOOL; Flags: DWORD; Variables: Pointer;
  Folder: PWideChar; constref Start: TStartupInfoW; out Info: TProcessInformation): BOOL; stdcall; external 'advapi32.dll';
function CreateJobObjectW(Security: Pointer; Name: PWideChar): THandle; stdcall; external 'kernel32.dll';
function SetInformationJobObject(Job: THandle; Which: Integer; Data: Pointer; Size: DWORD): BOOL; stdcall; external 'kernel32.dll';
function AssignProcessToJobObject(Job, Process: THandle): BOOL; stdcall; external 'kernel32.dll';
function TerminateJobObject(Job: THandle; Code: DWORD): BOOL; stdcall; external 'kernel32.dll';

function CreateDesktopW(Name, Device: PWideChar; Mode: Pointer; Flags, Access: DWORD; Security: Pointer): THandle; stdcall; external 'user32.dll';
function CloseDesktop(Desktop: THandle): BOOL; stdcall; external 'user32.dll';

procedure Failed(const AWhat: String);
begin
  raise EAiRun.CreateFmt('Could not run the copy of the program: %s: %s', [AWhat, SysErrorMessage(GetLastError)]);
end;

function LowToken: THandle;
var
  Mine: THandle;
  L: TMandatoryLabel;
begin
  Mine := 0;
  if not OpenProcessToken(GetCurrentProcess, TOKEN_DUPLICATE or TOKEN_QUERY or TOKEN_ADJUST_DEFAULT or
    TOKEN_ASSIGN_PRIMARY, Mine) then
    Failed('OpenProcessToken');
  try
    if not DuplicateTokenEx(Mine, 0, nil, 2, 1, Result) then
      Failed('DuplicateTokenEx');
  finally
    CloseHandle(Mine);
  end;
  L.Attributes := $20;
  if not ConvertStringSidToSidW(LowLevel, L.Sid) then
    Failed('SID');
  if not SetTokenInformation(Result, Integrity, @L, SizeOf(L) + GetLengthSid(L.Sid)) then
    Failed('SetTokenInformation');
  LocalFree(HLOCAL(L.Sid));
end;

procedure MakeFolder(const AFolder: String);
var
  A: TSecurityAttributes;
begin
  A := Default(TSecurityAttributes);
  A.nLength := SizeOf(A);
  if not ConvertStringSecurityDescriptorToSecurityDescriptorW(LowFolder, 1, A.lpSecurityDescriptor, nil) then
    Failed('label');
  if not CreateDirectoryW(PWideChar(UTF8Decode(AFolder)), @A) then
    Failed(AFolder);
  LocalFree(HLOCAL(A.lpSecurityDescriptor));
end;

{ Of this run alone, which the low process may use. The host takes the name for what it
  is, and makes no other. }
function NewDesktop(out AName: UnicodeString): THandle;
var
  A: TSecurityAttributes;
begin
  AName := UTF8Decode(Format('phosphor-look-%d-%d', [PtrUInt(GetProcessID), InterlockedIncrement(Copies)]));
  A := Default(TSecurityAttributes);
  A.nLength := SizeOf(A);
  if not ConvertStringSecurityDescriptorToSecurityDescriptorW(LowDesktop, 1, A.lpSecurityDescriptor, nil) then
    Failed('label');
  Result := CreateDesktopW(PWideChar(AName), nil, nil, 0, GENERIC_ALL, @A);
  LocalFree(HLOCAL(A.lpSecurityDescriptor));
  if Result = 0 then
    Failed('desktop');
end;

{ As CommandLineToArgvW reads it back. }
function Quoted(const S: String): String;
var
  I, Slashes: Integer;
begin
  Result := '"';
  Slashes := 0;
  for I := 1 to Length(S) do
  begin
    if S[I] = '"' then
      Result := Result + StringOfChar('\', Slashes + 1);
    if S[I] = '\' then
      Inc(Slashes)
    else
      Slashes := 0;
    Result := Result + S[I];
  end;
  Result := Result + StringOfChar('\', Slashes) + '"';
end;

procedure TAiRunner.Stop;
begin
  FLock.Enter;
  try
    FStopped := True;
    if FJob <> 0 then
      TerminateJobObject(FJob, 1);
  finally
    FLock.Leave;
  end;
end;

function TAiRunner.RunIt(const AWhat: TRunRequest; const AArgs: array of String;
  out ACode: Integer; out ASaid: String): TRunEnd;
var
  Token, Job, Input, Theirs, Mine, Desktop: THandle;
  DesktopName: UnicodeString;
  A: TSecurityAttributes;
  Start: TStartupInfoW;
  Info: TProcessInformation;
  Limits: TJobLimits;
  Line, Around: UnicodeString;
  List: TStringList;
  S: String;
  Code, Waiting, Got, Ui: DWORD;
  Part: array[0..16383] of AnsiChar;
  Ends: QWord;
  Taken: Int64;
  Over: Boolean;
begin
  ASaid := '';
  ACode := -1;
  Result := reTooLong;
  Token := 0;
  Input := INVALID_HANDLE_VALUE;
  Theirs := 0;
  Mine := 0;
  Desktop := 0;
  Job := CreateJobObjectW(nil, nil);
  try
    Limits := Default(TJobLimits);
    Limits.Flags := KillOnClose or LimitMemory or LimitProcesses;
    Limits.JobMemory := MostMemory;
    Limits.Processes := 8;
    Ui := EveryUiLimit;
    if (Job = 0) or not SetInformationJobObject(Job, ExtendedLimits, @Limits, SizeOf(Limits)) or
      not SetInformationJobObject(Job, UiLimits, @Ui, SizeOf(Ui)) then
      Failed('job');
    Token := LowToken;
    A := Default(TSecurityAttributes);
    A.nLength := SizeOf(A);
    A.bInheritHandle := True;
    Input := CreateFileW(PWideChar(UTF8Decode(AWhat.Folder + 'input.txt')), GENERIC_READ, FILE_SHARE_READ, @A, OPEN_EXISTING, 0, 0);
    if Input = INVALID_HANDLE_VALUE then
      Failed('input.txt');
    if not CreatePipe(Mine, Theirs, @A, 65536) then
      Failed('pipe');
    SetHandleInformation(Mine, HANDLE_FLAG_INHERIT, 0);
    Start := Default(TStartupInfoW);
    Start.cb := SizeOf(Start);
    Start.dwFlags := STARTF_USESTDHANDLES;
    Start.hStdInput := Input;
    Start.hStdOutput := Theirs;
    Start.hStdError := Theirs;
    if AWhat.Steps <> '' then
    begin
      Desktop := NewDesktop(DesktopName);
      Start.lpDesktop := PWideChar(DesktopName);
    end;
    Line := UTF8Decode(Quoted(AWhat.Host));
    for S in AArgs do
      Line := Line + UTF8Decode(' ' + Quoted(S));
    UniqueString(Line);
    List := TStringList.Create;
    try
      Surroundings(AWhat.Folder + 'temp', AWhat.Steps <> '', List);
      List.Sort;
      Around := '';
      for S in List do
        Around := Around + UTF8Decode(S) + #0;
      Around := Around + #0;
    finally
      List.Free;
    end;
    if not CreateProcessAsUserW(Token, nil, PWideChar(Line), nil, nil, True, CREATE_SUSPENDED or UnicodeVariables or NoConsole,
      PWideChar(Around), PWideChar(UTF8Decode(ExtractFilePath(CopyOf(AWhat.Folder) + SetDirSeparators(AWhat.ProgramPath)))), Start, Info) then
      Failed(AWhat.Host);
    CloseHandle(Theirs);
    Theirs := 0;
    try
      { Before its first instruction: whatever it starts ends with it. }
      if not AssignProcessToJobObject(Job, Info.hProcess) then
      begin
        TerminateProcess(Info.hProcess, 1);
        Failed('AssignProcessToJobObject');
      end;
      FLock.Enter;
      FJob := Job;
      if FStopped then
        TerminateJobObject(Job, 1);
      FLock.Leave;
      ResumeThread(Info.hThread);
      Ends := GetTickCount64 + QWord(AWhat.Seconds) * 1000;
      Taken := 0;
      repeat
        { Before what it said: what it says after this is taken in the last turn. }
        Over := WaitForSingleObject(Info.hProcess, 10) = WAIT_OBJECT_0;
        Waiting := 0;
        while (Taken <= MostTaken) and PeekNamedPipe(Mine, nil, 0, nil, @Waiting, nil) and (Waiting > 0) do
        begin
          Got := 0;
          if not ReadFile(Mine, Part, SizeOf(Part), Got, nil) or (Got = 0) then
            Break;
          SetString(S, PAnsiChar(@Part[0]), Got);
          if Length(ASaid) <= MostSaid then
            ASaid := ASaid + S;
          Inc(Taken, Got);
        end;
        if Taken > MostTaken then
          Result := reTooMuch
        else if Over then
          Result := reDone;
      until Over or (Taken > MostTaken) or (GetTickCount64 > Ends);
      if (Result = reDone) and GetExitCodeProcess(Info.hProcess, Code) then
        ACode := LongInt(Code);
    finally
      TerminateJobObject(Job, 1);
      WaitForSingleObject(Info.hProcess, 5000);
      CloseHandle(Info.hThread);
      CloseHandle(Info.hProcess);
    end;
  finally
    FLock.Enter;
    FJob := 0;
    FLock.Leave;
    if Theirs <> 0 then
      CloseHandle(Theirs);
    if Mine <> 0 then
      CloseHandle(Mine);
    if Input <> INVALID_HANDLE_VALUE then
      CloseHandle(Input);
    if Token <> 0 then
      CloseHandle(Token);
    if Desktop <> 0 then
      CloseDesktop(Desktop);
    if Job <> 0 then
      CloseHandle(Job);
  end;
end;

{$ELSE}

procedure MakeFolder(const AFolder: String);
begin
  if fpMkdir(AFolder, &700) <> 0 then
    raise EAiRun.CreateFmt('Could not make a copy of the program: %s: %s', [AFolder, SysErrorMessage(fpGetErrno)]);
end;

function setpgid(Process, Group: TPid): LongInt; cdecl; external 'c';

type
  { What happens in the new process before the program starts. }
  TInside = class
  public
    Rules, Input: LongInt;
    procedure Enter(Sender: TObject);
  end;

{$IFDEF LINUX}
const
  CreateRules = 444;           // the numbers of the calls, the same in every processor
  AddRule = 445;
  RestrictItself = 446;
  NoNewPrivileges = 38;
  WriteFile_ = 1 shl 1;
  { Write, remove, create of every kind. }
  Writes = WriteFile_ or (((1 shl 13) - 1) and not ((1 shl 4) - 1));
  Moves = 1 shl 13;            // since the version 2
  Cuts = 1 shl 14;             // since the version 3
  O_PATH = &10000000;
  O_CLOEXEC = &2000000;

type
  TPathRule = packed record
    Allowed: QWord;
    Folder: LongInt;
  end;

function prctl(Option: LongInt; A, B, C, D: PtrUInt): LongInt; cdecl; external 'c';

function MakeRules(const AFolder: String): LongInt;
var
  Version: TSysResult;
  All: QWord;

  procedure Allow(const AName: String; AWhat: QWord);
  var
    R: TPathRule;
  begin
    R.Allowed := AWhat;
    R.Folder := fpOpen(PAnsiChar(AName), O_PATH or O_CLOEXEC, 0);
    if R.Folder < 0 then
      Exit;
    do_syscall(AddRule, Result, 1, TSysParam(@R), 0);
    fpClose(R.Folder);
  end;

begin
  Version := do_syscall(CreateRules, 0, 0, 1);
  if Version < 1 then
    raise EAiRun.Create('Could not run the copy of the program: this Linux cannot keep it inside its folder (Landlock, Linux 5.13 or later)');
  All := Writes;
  if Version >= 2 then
    All := All or Moves;
  if Version >= 3 then
    All := All or Cuts;
  Result := do_syscall(CreateRules, TSysParam(@All), SizeOf(All), 0);
  if Result < 0 then
    raise EAiRun.Create('Could not run the copy of the program: Landlock');
  Allow(AFolder, All);
  Allow('/dev/null', WriteFile_);
  Allow('/dev/tty', WriteFile_);
end;
{$ENDIF}

{$IFDEF DARWIN}
function realpath(Name, Room: PAnsiChar): PAnsiChar; cdecl; external 'c';

{ The rules are about the folder where the links lead: /tmp is one. }
function RealFolder(const AFolder: String): String;
var
  Room: array[0..4095] of AnsiChar;
begin
  Room[0] := #0;
  if realpath(PAnsiChar(AFolder), @Room[0]) = nil then
    raise EAiRun.Create('Could not run the copy of the program: ' + AFolder);
  Result := PAnsiChar(@Room[0]);
end;
{$ENDIF}

procedure TInside.Enter(Sender: TObject);
{$IFDEF LINUX}
var
  Most: TRLimit;
{$ENDIF}
begin
  { A group of its own: whatever it starts ends with it. }
  setpgid(0, 0);
  if fpDup2(Input, 0) < 0 then
    fpExit(127);
  {$IFDEF LINUX}
  Most.rlim_cur := MostMemory;
  Most.rlim_max := MostMemory;
  fpSetRLimit(RLIMIT_DATA, @Most);
  if (prctl(NoNewPrivileges, 1, 0, 0, 0) <> 0) or (do_syscall(RestrictItself, Rules, 0) <> 0) then
    fpExit(127);
  {$ENDIF}
end;

procedure TAiRunner.Stop;
begin
  FLock.Enter;
  try
    FStopped := True;
    if FJob <> 0 then
      fpKill(-TPid(FJob), SIGKILL);
  finally
    FLock.Leave;
  end;
end;

function TAiRunner.RunIt(const AWhat: TRunRequest; const AArgs: array of String;
  out ACode: Integer; out ASaid: String): TRunEnd;
var
  P: TProcess;
  Inside: TInside;
  Part: array[0..16383] of AnsiChar;
  Ends: QWord;
  Taken: Int64;
  N: Integer;
  S: String;
  Over: Boolean;
  {$IFDEF DARWIN}
  Real, Net: String;
  {$ENDIF}
begin
  ASaid := '';
  ACode := -1;
  Result := reTooLong;
  Inside := TInside.Create;
  Inside.Rules := -1;
  Inside.Input := -1;
  P := TProcess.Create(nil);
  try
    Inside.Input := fpOpen(PAnsiChar(AWhat.Folder + 'input.txt'), O_RDONLY, 0);
    if Inside.Input < 0 then
      raise EAiRun.Create('Could not run the copy of the program: input.txt');
    {$IFDEF LINUX}
    Inside.Rules := MakeRules(AWhat.Folder);
    P.Executable := AWhat.Host;
    {$ELSE}
    P.Executable := '/usr/bin/sandbox-exec';
    Real := StringReplace(StringReplace(RealFolder(AWhat.Folder), '\', '\\', [rfReplaceAll]), '"', '\"', [rfReplaceAll]);
    Net := '';
    if not AWhat.Network then
      Net := '(deny network*)';
    P.Parameters.Add('-p');
    P.Parameters.Add('(version 1)(allow default)' + Net +
      '(deny mach-lookup (global-name "com.apple.pasteboard.1"))(deny file-write*)(allow file-write* (subpath "' + Real + '") (literal "/dev/null") (literal "/dev/tty"))');
    P.Parameters.Add(AWhat.Host);
    {$ENDIF}
    for S in AArgs do
      P.Parameters.Add(S);
    P.CurrentDirectory := ExtractFilePath(CopyOf(AWhat.Folder) + AWhat.ProgramPath);
    Surroundings(AWhat.Folder + 'temp', AWhat.Steps <> '', P.Environment);
    P.Options := [poUsePipes, poPassInput, poStderrToOutPut];
    P.OnForkEvent := @Inside.Enter;
    P.Execute;
    { Here too: the other process may not have got there yet. }
    setpgid(P.ProcessID, P.ProcessID);
    FLock.Enter;
    FJob := P.ProcessID;
    if FStopped then
      fpKill(-P.ProcessID, SIGKILL);
    FLock.Leave;
    try
      Ends := GetTickCount64 + QWord(AWhat.Seconds) * 1000;
      Taken := 0;
      repeat
        Over := not P.Running;
        while (Taken <= MostTaken) and (P.Output.NumBytesAvailable > 0) do
        begin
          N := P.Output.Read(Part, SizeOf(Part));
          if N <= 0 then
            Break;
          SetString(S, PAnsiChar(@Part[0]), N);
          if Length(ASaid) <= MostSaid then
            ASaid := ASaid + S;
          Inc(Taken, N);
        end;
        if Taken > MostTaken then
          Result := reTooMuch
        else if Over then
          Result := reDone
        else
          Sleep(10);
      until Over or (Taken > MostTaken) or (GetTickCount64 > Ends);
      if Result = reDone then
        ACode := P.ExitCode;
    finally
      FLock.Enter;
      FJob := 0;
      fpKill(-P.ProcessID, SIGKILL);
      FLock.Leave;
      P.WaitOnExit(5000);
    end;
  finally
    if Inside.Rules >= 0 then
      fpClose(Inside.Rules);
    if Inside.Input >= 0 then
      fpClose(Inside.Input);
    P.Free;
    Inside.Free;
  end;
end;

{$ENDIF}

constructor TAiRunner.Create;
begin
  inherited Create;
  FLock := SyncObjs.TCriticalSection.Create;
end;

destructor TAiRunner.Destroy;
begin
  FLock.Free;
  inherited Destroy;
end;

procedure TAiRunner.Ready;
begin
  FLock.Enter;
  FStopped := False;
  FLock.Leave;
end;

function TAiRunner.Run(const AWhat: TRunRequest; out ACode: Integer;
  out ASaid: String): TRunEnd;
var
  Name: String;
  F: TFileStream;
  Args: TStringArray;
  Cut: Integer;
begin
  ACode := -1;
  ASaid := '';
  if FStopped then
    Exit(reStopped);
  F := TFileStream.Create(AWhat.Folder + 'input.txt', fmCreate);
  try
    if AWhat.Input <> '' then
      F.WriteBuffer(AWhat.Input[1], Length(AWhat.Input));
  finally
    F.Free;
  end;
  Name := CopyOf(AWhat.Folder) + SetDirSeparators(AWhat.ProgramPath);
  if AWhat.CheckOnly then
    Args := ['compile', '--check', Name, AWhat.Folder + 'temp' + PathDelim + 'out.pbc']
  else if AWhat.Steps <> '' then
  begin
    { It ends itself some seconds before it is ended, and says at which step it was. }
    Args := ['look', '--to', LookOf(AWhat.Folder), '--do', AWhat.Steps,
      '--for', IntToStr(AWhat.Seconds - LookEnds), '--sandbox', AWhat.Folder + 'app'];
    if not AWhat.Network then
      Args := Concat(Args, ['--no-network']);
    Args := Concat(Args, [Name]);
  end
  else if AWhat.Network then
    Args := ['--sandbox', AWhat.Folder + 'app', '--no-clipboard', Name]
  else
    Args := ['--sandbox', AWhat.Folder + 'app', '--no-clipboard', '--no-network', Name];
  Result := RunIt(AWhat, Args, ACode, ASaid);
  if FStopped then
    Result := reStopped;

  ASaid := StringReplace(ASaid, #13#10, #10, [rfReplaceAll]);
  if Length(ASaid) > MostSaid then
  begin
    Cut := MostSaid;
    while (Cut > MostSaid div 2) and (ASaid[Cut] <> #10) do
      Dec(Cut);
    ASaid := Copy(ASaid, 1, Cut) + '... (cut here)';
  end;
  ASaid := StringReplace(ASaid, CopyOf(AWhat.Folder), '', [rfReplaceAll]);
  ASaid := StringReplace(ASaid, StringReplace(CopyOf(AWhat.Folder), '\', '/', [rfReplaceAll]), '', [rfReplaceAll]);
  ASaid := StringReplace(ASaid, AWhat.Folder, '', [rfReplaceAll]);
  { A service takes only UTF-8, and a program writes what it wants. }
  Utf8FixBroken(ASaid);
end;

end.
