unit uphosphorsettings;

{ What the editor remembers between runs.

  An INI file under the platform's per-user configuration directory, which is
  %APPDATA%\phosphoride\ on Windows and ~/.config/phosphoride/ on Linux. Not the
  registry, and not a file beside the executable: a portable-looking editor that
  writes next to itself fails the moment it is installed into Program Files, and
  that failure is silent.

  Every setting has a default that makes the editor work with nothing configured,
  because the first run happens before there is a file to read. Load never throws:
  a corrupt or half-written settings file leaves the defaults standing, since
  refusing to start over a preferences file is a worse outcome than losing a
  window position.

  HostPath is the interesting one. Empty means "find it" -- the search in
  uphosphorhost runs and whatever it turns up is used, without being written back.
  Writing a discovered path back would freeze a lucky guess into a decision the
  user never made, and the first thing that moves would then be wrong forever. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, ulookcolors;

const
  MaxRecentFiles = 12;

type
  TPhosphorSettings = class
  private
    FFileName: String;
    FRecent: TStringList;
    function GetRecentCount: Integer;
    function GetRecent(AIndex: Integer): String;
  public
    { The phosphor binary to drive. Empty means "search for one on every start". }
    HostPath: String;

    { Editor appearance. }
    FontName: String;
    FontSize: Integer;
    TabWidth: Integer;
    UseSpaces: Boolean;
    ShowLineNumbers: Boolean;
    HighlightCurrentLine: Boolean;
    RightMargin: Integer;
    Look: TLook;

    { HOW FAR UP THE TIERS COMPLETION MAY REACH, as the ordinal of
      TPhosphorTier: 0 core only, 1 core and package, 2 everything.

      Stored as an integer rather than as the enum so that this unit stays free
      of uphosphorlang -- settings are strings and numbers in an .ini, and a
      setting that needs a type from another unit to be read is a setting that
      cannot be read by anything else.

      THE DEFAULT IS PACKAGE, NOT EVERYTHING. The console host links every
      package, so those names run wherever `phosphor` does; a GUI name needs a
      graphical session to have been reachable when the program STARTED, and
      offering it with the same weight as `println` is how a program that works
      on its author's desktop reaches a server and stops. Someone writing a GUI
      program turns it up once. }
    CompletionTier: Integer;

    { Behaviour. }
    SaveBeforeRun: Boolean;
    ClearOutputOnRun: Boolean;
    UseSandbox: Boolean;
    { Where --sandbox points when UseSandbox is on. Empty means the directory the
      script itself is in, which is the only default that is not a surprise. }
    SandboxRoot: String;

    { Window geometry, restored on start. Width = 0 means "never saved yet". }
    WindowLeft, WindowTop, WindowWidth, WindowHeight: Integer;
    WindowMaximised: Boolean;
    OutputPaneHeight: Integer;

    { The assistant. Its keys are in the keyring of the system, and never here. }
    AssistantShown: Boolean;
    AssistantWidth: Integer;
    { As uaiservices writes a model; '' for the first one. }
    AssistantModel: String;
    { How many times it may correct a program in one request. }
    AssistantAttempts: Integer;

    constructor Create(const AFileName: String = '');
    destructor Destroy; override;

    procedure Load;
    procedure Save;
    procedure ResetToDefaults;

    procedure AddRecentFile(const APath: String);
    procedure RemoveRecentFile(const APath: String);
    procedure ClearRecentFiles;

    property FileName: String read FFileName;
    property RecentCount: Integer read GetRecentCount;
    property Recent[AIndex: Integer]: String read GetRecent;
  end;

{ The per-user settings path this program uses. Exposed so the About box can show
  it -- "where does it keep its settings" should not require reading the source. }
function DefaultSettingsFileName: String;

implementation

uses
  IniFiles, LazFileUtils, LazUTF8;

function DefaultSettingsFileName: String;
begin
  { GetAppConfigDir(False) already answers per-platform: %APPDATA%\<app>\ on
    Windows, ~/.config/<app>/ on Linux. The application name is set in the .lpr. }
  Result := GetEnvironmentVariableUTF8('PHOSPHORIDE_CONFIG');
  { For a second one that must not touch the settings of the first, such as in a test. }
  if Result = '' then
    Result := IncludeTrailingPathDelimiter(GetAppConfigDir(False)) + 'phosphoride.ini';
end;

constructor TPhosphorSettings.Create(const AFileName: String);
begin
  inherited Create;
  FRecent := TStringList.Create;
  if AFileName = '' then
    FFileName := DefaultSettingsFileName
  else
    FFileName := AFileName;
  ResetToDefaults;
end;

destructor TPhosphorSettings.Destroy;
begin
  FRecent.Free;
  inherited Destroy;
end;

procedure TPhosphorSettings.ResetToDefaults;
begin
  HostPath := '';

  { A fixed-pitch face that exists on a clean install of each platform. SynEdit
    will fall back to something monospaced if neither is there, but starting from
    a name that is actually present avoids a first impression rendered in a
    proportional font. }
  {$IFDEF WINDOWS}
  FontName := 'Consolas';
  {$ELSE}
  {$IFDEF DARWIN}
  FontName := 'Menlo';
  {$ELSE}
  { A fontconfig alias, so it resolves to whatever monospaced face the
    distribution actually installed. A concrete name like 'DejaVu Sans Mono' is
    a guess about someone else's machine. }
  FontName := 'Monospace';
  {$ENDIF}
  {$ENDIF}
  { A point is a pixel on a Mac, and 4/3 of one elsewhere. }
  FontSize := {$IFDEF DARWIN}13{$ELSE}10{$ENDIF};
  TabWidth := 4;
  UseSpaces := True;
  ShowLineNumbers := True;
  HighlightCurrentLine := True;
  RightMargin := 0;         // off: Phosphor has no line-length convention
  Look := lkSystem;
  CompletionTier := 1;      // core + package; see the field's note

  SaveBeforeRun := True;
  ClearOutputOnRun := True;
  UseSandbox := False;
  SandboxRoot := '';

  WindowLeft := 0;
  WindowTop := 0;
  WindowWidth := 0;
  WindowHeight := 0;
  WindowMaximised := False;
  OutputPaneHeight := 180;

  AssistantShown := False;
  AssistantWidth := 400;
  AssistantModel := '';
  AssistantAttempts := 5;

  FRecent.Clear;
end;

procedure TPhosphorSettings.Load;
var
  Ini: TIniFile;
  I: Integer;
  Path: String;
begin
  if not FileExistsUTF8(FFileName) then
    Exit;
  try
    Ini := TIniFile.Create(FFileName);
    try
      HostPath := Ini.ReadString('host', 'path', HostPath);

      FontName := Ini.ReadString('editor', 'font', FontName);
      FontSize := Ini.ReadInteger('editor', 'fontsize', FontSize);
      TabWidth := Ini.ReadInteger('editor', 'tabwidth', TabWidth);
      UseSpaces := Ini.ReadBool('editor', 'usespaces', UseSpaces);
      ShowLineNumbers := Ini.ReadBool('editor', 'linenumbers', ShowLineNumbers);
      HighlightCurrentLine := Ini.ReadBool('editor', 'currentline', HighlightCurrentLine);
      RightMargin := Ini.ReadInteger('editor', 'rightmargin', RightMargin);
      Look := LookFrom(Ini.ReadString('window', 'theme', ''));
      { From before 2026-12-30, when dark was only the text. False was what it had unless
        somebody chose, so it says nothing. }
      if not Ini.ValueExists('window', 'theme') and Ini.ReadBool('editor', 'dark', False) then
        Look := lkDark;
      CompletionTier := Ini.ReadInteger('editor', 'completiontier', CompletionTier);
      { An .ini is a file a person can edit, so the value that comes back is an
        input and not a promise. }
      if CompletionTier < 0 then
        CompletionTier := 0;
      if CompletionTier > 2 then
        CompletionTier := 2;

      SaveBeforeRun := Ini.ReadBool('run', 'savefirst', SaveBeforeRun);
      ClearOutputOnRun := Ini.ReadBool('run', 'clearoutput', ClearOutputOnRun);
      UseSandbox := Ini.ReadBool('run', 'sandbox', UseSandbox);
      SandboxRoot := Ini.ReadString('run', 'sandboxroot', SandboxRoot);

      WindowLeft := Ini.ReadInteger('window', 'left', WindowLeft);
      WindowTop := Ini.ReadInteger('window', 'top', WindowTop);
      WindowWidth := Ini.ReadInteger('window', 'width', WindowWidth);
      WindowHeight := Ini.ReadInteger('window', 'height', WindowHeight);
      WindowMaximised := Ini.ReadBool('window', 'maximised', WindowMaximised);
      OutputPaneHeight := Ini.ReadInteger('window', 'outputheight', OutputPaneHeight);

      AssistantShown := Ini.ReadBool('assistant', 'shown', AssistantShown);
      AssistantWidth := Ini.ReadInteger('assistant', 'width', AssistantWidth);
      AssistantModel := Ini.ReadString('assistant', 'model', AssistantModel);
      AssistantAttempts := Ini.ReadInteger('assistant', 'attempts', AssistantAttempts);
      if AssistantAttempts < 1 then
        AssistantAttempts := 1;
      if AssistantAttempts > 20 then
        AssistantAttempts := 20;

      FRecent.Clear;
      for I := 1 to MaxRecentFiles do
      begin
        Path := Ini.ReadString('recent', 'file' + IntToStr(I), '');
        if Path <> '' then
          FRecent.Add(Path);
      end;
    finally
      Ini.Free;
    end;
  except
    { A settings file that will not parse is not worth refusing to start over.
      The defaults are already in place; the next Save rewrites the file. }
    on E: Exception do
      ;
  end;
end;

procedure TPhosphorSettings.Save;
var
  Ini: TIniFile;
  I: Integer;
begin
  try
    if not ForceDirectoriesUTF8(ExtractFilePath(FFileName)) then
      Exit;
    Ini := TIniFile.Create(FFileName);
    try
      Ini.WriteString('host', 'path', HostPath);

      Ini.WriteString('editor', 'font', FontName);
      Ini.WriteInteger('editor', 'fontsize', FontSize);
      Ini.WriteInteger('editor', 'tabwidth', TabWidth);
      Ini.WriteBool('editor', 'usespaces', UseSpaces);
      Ini.WriteBool('editor', 'linenumbers', ShowLineNumbers);
      Ini.WriteBool('editor', 'currentline', HighlightCurrentLine);
      Ini.WriteInteger('editor', 'rightmargin', RightMargin);
      Ini.WriteString('window', 'theme', LOOK_NAMES[Look]);
      Ini.DeleteKey('editor', 'dark');
      Ini.WriteInteger('editor', 'completiontier', CompletionTier);

      Ini.WriteBool('run', 'savefirst', SaveBeforeRun);
      Ini.WriteBool('run', 'clearoutput', ClearOutputOnRun);
      Ini.WriteBool('run', 'sandbox', UseSandbox);
      Ini.WriteString('run', 'sandboxroot', SandboxRoot);

      Ini.WriteInteger('window', 'left', WindowLeft);
      Ini.WriteInteger('window', 'top', WindowTop);
      Ini.WriteInteger('window', 'width', WindowWidth);
      Ini.WriteInteger('window', 'height', WindowHeight);
      Ini.WriteBool('window', 'maximised', WindowMaximised);
      Ini.WriteInteger('window', 'outputheight', OutputPaneHeight);

      Ini.WriteBool('assistant', 'shown', AssistantShown);
      Ini.WriteInteger('assistant', 'width', AssistantWidth);
      Ini.WriteString('assistant', 'model', AssistantModel);
      Ini.WriteInteger('assistant', 'attempts', AssistantAttempts);

      Ini.EraseSection('recent');
      for I := 0 to FRecent.Count - 1 do
        Ini.WriteString('recent', 'file' + IntToStr(I + 1), FRecent[I]);

      Ini.UpdateFile;
    finally
      Ini.Free;
    end;
  except
    on E: Exception do
      ;
  end;
end;

function TPhosphorSettings.GetRecentCount: Integer;
begin
  Result := FRecent.Count;
end;

function TPhosphorSettings.GetRecent(AIndex: Integer): String;
begin
  Result := FRecent[AIndex];
end;

procedure TPhosphorSettings.AddRecentFile(const APath: String);
begin
  if APath = '' then
    Exit;
  RemoveRecentFile(APath);
  FRecent.Insert(0, APath);
  while FRecent.Count > MaxRecentFiles do
    FRecent.Delete(FRecent.Count - 1);
end;

procedure TPhosphorSettings.RemoveRecentFile(const APath: String);
var
  I: Integer;
begin
  for I := FRecent.Count - 1 downto 0 do
    if CompareFilenames(FRecent[I], APath) = 0 then
      FRecent.Delete(I);
end;

procedure TPhosphorSettings.ClearRecentFiles;
begin
  FRecent.Clear;
end;

end.
