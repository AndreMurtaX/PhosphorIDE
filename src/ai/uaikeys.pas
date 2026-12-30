unit uaikeys;

{ FROM THE ASSISTANT OF OCTAFLEX STUDIO, by the same author.

  A secret of the person, where any program of the same person can read it and nobody else
  can: in the Windows Credential Manager ("Windows Credentials", with the name), in the
  Keychain of the Mac, or in the keyring of a Linux desktop. Never in a file: without a keyring, it is not kept. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  ECredential = class(Exception);

{ False: there is none. }
function ReadSecret(const Name: string; out Secret: string): Boolean;
function HasSecret(const Name: string): Boolean;
procedure WriteSecret(const Name, Secret: string);
procedure DeleteSecret(const Name: string);
{ Over the letters in the memory, and not only without them. }
procedure Wipe(var Secret: string);

{ The name of the key of a service in the keyring. }
function KeyName(const Service: string): string;

implementation

{$ifdef WINDOWS}
uses
  Windows;
{$endif}
{$ifdef LINUX}
uses
  DynLibs;
{$endif}
{$ifdef DARWIN}
{$linkframework Security}
{$linkframework CoreFoundation}
{$endif}

resourcestring
  {$ifdef WINDOWS}
  SCannotKeep = 'Windows did not keep the key: %s';
  {$else}
  SCannotKeep = 'The keyring of the system did not keep the key: %s';
  {$endif}
  {$ifdef LINUX}
  SNoKeyring = 'install libsecret and a keyring, such as gnome-keyring';
  {$endif}

procedure Zero(P: PByte; Size: SizeInt);
begin
  while Size > 0 do
  begin
    P^ := 0;
    Inc(P);
    Dec(Size);
  end;
end;

procedure Wipe(var Secret: string);
begin
  if Secret <> '' then
  begin
    UniqueString(Secret);
    Zero(PByte(PAnsiChar(Secret)), Length(Secret));
  end;
  Secret := '';
end;

function KeyName(const Service: string): string;
begin
  Result := 'PhosphorIDE ' + Service;
end;

function HasSecret(const Name: string): Boolean;
var
  S: string;
begin
  Result := ReadSecret(Name, S);
  Wipe(S);
end;

{$ifdef WINDOWS}

type
  PCredential = ^TCredential;
  TCredential = record
    Flags, Kind: DWORD;
    Target, Comment: PWideChar;
    Written: TFileTime;
    Size: DWORD;
    Data: PByte;
    Lasts, Attributes: DWORD;
    AttributeList: Pointer;
    Alias, User: PWideChar;
  end;

const
  GENERIC = 1;                 // CRED_TYPE_GENERIC
  THIS_COMPUTER = 2;           // CRED_PERSIST_LOCAL_MACHINE: this person, on this computer
  NOT_FOUND = 1168;

function CredReadW(Target: PWideChar; Kind, Flags: DWORD; out C: PCredential): BOOL; stdcall; external 'advapi32.dll';
function CredWriteW(C: PCredential; Flags: DWORD): BOOL; stdcall; external 'advapi32.dll';
function CredDeleteW(Target: PWideChar; Kind, Flags: DWORD): BOOL; stdcall; external 'advapi32.dll';
procedure CredFree(C: Pointer); stdcall; external 'advapi32.dll';

function ReadSecret(const Name: string; out Secret: string): Boolean;
var
  C: PCredential;
begin
  Secret := '';
  Result := CredReadW(PWideChar(UTF8Decode(Name)), GENERIC, 0, C);
  if not Result then
    Exit;
  SetString(Secret, PAnsiChar(C^.Data), C^.Size);
  Zero(C^.Data, C^.Size);
  CredFree(C);
  Result := Secret <> '';
end;

procedure WriteSecret(const Name, Secret: string);
var
  C: TCredential;
  Target: UnicodeString;
begin
  C := Default(TCredential);
  Target := UTF8Decode(Name);
  C.Kind := GENERIC;
  C.Target := PWideChar(Target);
  C.User := 'PhosphorIDE';
  C.Size := Length(Secret);
  C.Data := PByte(PAnsiChar(Secret));
  C.Lasts := THIS_COMPUTER;
  if not CredWriteW(@C, 0) then
    raise ECredential.CreateFmt(SCannotKeep, [SysErrorMessage(GetLastError)]);
end;

procedure DeleteSecret(const Name: string);
begin
  if not CredDeleteW(PWideChar(UTF8Decode(Name)), GENERIC, 0) and (GetLastError <> NOT_FOUND) then
    raise ECredential.CreateFmt(SCannotKeep, [SysErrorMessage(GetLastError)]);
end;

{$endif}

{$ifdef DARWIN}

const
  ACCOUNT = 'PhosphorIDE';
  MISSING = -25300;            // errSecItemNotFound

function SecKeychainFindGenericPassword(Keychain: Pointer; NameSize: LongWord; Name: PAnsiChar;
  AccountSize: LongWord; Account_: PAnsiChar; Size: PLongWord; Data, Item: PPointer): LongInt; cdecl; external;
function SecKeychainAddGenericPassword(Keychain: Pointer; NameSize: LongWord; Name: PAnsiChar;
  AccountSize: LongWord; Account_: PAnsiChar; Size: LongWord; Data: Pointer; Item: PPointer): LongInt; cdecl; external;
function SecKeychainItemDelete(Item: Pointer): LongInt; cdecl; external;
function SecKeychainItemFreeContent(Attributes, Data: Pointer): LongInt; cdecl; external;
procedure CFRelease(P: Pointer); cdecl; external;

function Find(const Name: string; Size: PLongWord; Data, Item: PPointer): LongInt;
begin
  Result := SecKeychainFindGenericPassword(nil, Length(Name), PAnsiChar(Name), Length(ACCOUNT), ACCOUNT, Size, Data, Item);
end;

function ReadSecret(const Name: string; out Secret: string): Boolean;
var
  Size: LongWord;
  Data: Pointer;
begin
  Secret := '';
  Size := 0;
  Data := nil;
  if Find(Name, @Size, @Data, nil) = 0 then
  begin
    SetString(Secret, PAnsiChar(Data), Size);
    Zero(Data, Size);
    SecKeychainItemFreeContent(nil, Data);
  end;
  Result := Secret <> '';
end;

procedure DeleteSecret(const Name: string);
var
  Item: Pointer;
  E: LongInt;
begin
  Item := nil;
  E := Find(Name, nil, nil, @Item);
  if E = 0 then
  begin
    E := SecKeychainItemDelete(Item);
    CFRelease(Item);
  end;
  if (E <> 0) and (E <> MISSING) then
    raise ECredential.CreateFmt(SCannotKeep, ['Keychain ' + IntToStr(E)]);
end;

procedure WriteSecret(const Name, Secret: string);
var
  E: LongInt;
begin
  DeleteSecret(Name);
  E := SecKeychainAddGenericPassword(nil, Length(Name), PAnsiChar(Name), Length(ACCOUNT), ACCOUNT,
    Length(Secret), PAnsiChar(Secret), nil);
  if E <> 0 then
    raise ECredential.CreateFmt(SCannotKeep, ['Keychain ' + IntToStr(E)]);
end;

{$endif}

{$ifdef LINUX}

{ libsecret, opened when it is needed: the editor starts without it. }
type
  PGError = ^TGError;
  TGError = record
    Domain: LongWord;
    Code: LongInt;
    Text: PAnsiChar;
  end;
  TSchema = record
    Name: PAnsiChar;
    Flags: LongInt;
    Attributes: array[0..31] of record
      Name: PAnsiChar;
      Kind: LongInt;           // 0: a string
    end;
    Reserved: LongInt;
    More: array[1..7] of Pointer;
  end;

var
  Lib, Glib: TLibHandle;
  Schema: TSchema;
  HashOfText, EqualText: Pointer;
  NewTable: function(Hash, Equal: Pointer): Pointer; cdecl;
  Insert: function(Table, Key, Value: Pointer): LongInt; cdecl;
  FreeTable: procedure(Table: Pointer); cdecl;
  FreeError: procedure(E: PGError); cdecl;
  Lookup: function(S, Table, Cancel: Pointer; var E: PGError): PAnsiChar; cdecl;
  Store: function(S, Table: Pointer; Where, Title, Secret: PAnsiChar; Cancel: Pointer; var E: PGError): LongInt; cdecl;
  Clear: function(S, Table, Cancel: Pointer; var E: PGError): LongInt; cdecl;
  FreeSecret: procedure(P: PAnsiChar); cdecl;

function Ready: Boolean;
begin
  if Lib = NilHandle then
  begin
    Glib := LoadLibrary('libglib-2.0.so.0');
    Lib := LoadLibrary('libsecret-1.so.0');
    if (Glib = NilHandle) or (Lib = NilHandle) then
      Exit(False);
    HashOfText := GetProcedureAddress(Glib, 'g_str_hash');
    EqualText := GetProcedureAddress(Glib, 'g_str_equal');
    Pointer(NewTable) := GetProcedureAddress(Glib, 'g_hash_table_new');
    Pointer(Insert) := GetProcedureAddress(Glib, 'g_hash_table_insert');
    Pointer(FreeTable) := GetProcedureAddress(Glib, 'g_hash_table_destroy');
    Pointer(FreeError) := GetProcedureAddress(Glib, 'g_error_free');
    Pointer(Lookup) := GetProcedureAddress(Lib, 'secret_password_lookupv_sync');
    Pointer(Store) := GetProcedureAddress(Lib, 'secret_password_storev_sync');
    Pointer(Clear) := GetProcedureAddress(Lib, 'secret_password_clearv_sync');
    Pointer(FreeSecret) := GetProcedureAddress(Lib, 'secret_password_free');
    Schema := Default(TSchema);
    Schema.Name := 'phosphoride.secret';
    Schema.Attributes[0].Name := 'name';
  end;
  Result := Assigned(NewTable) and Assigned(Lookup) and Assigned(Store) and Assigned(Clear) and Assigned(FreeSecret);
end;

function TableOf(const Name: string): Pointer;
begin
  Result := NewTable(HashOfText, EqualText);
  Insert(Result, PAnsiChar('name'), PAnsiChar(Name));
end;

procedure Complain(E: PGError);
var
  Text: string;
begin
  if E = nil then
    Exit;
  Text := E^.Text;
  FreeError(E);
  raise ECredential.CreateFmt(SCannotKeep, [Text]);
end;

function ReadSecret(const Name: string; out Secret: string): Boolean;
var
  Table: Pointer;
  E: PGError;
  P: PAnsiChar;
begin
  Secret := '';
  if not Ready then
    Exit(False);
  E := nil;
  Table := TableOf(Name);
  P := Lookup(@Schema, Table, nil, E);
  FreeTable(Table);
  if E <> nil then
    FreeError(E);
  if P <> nil then
  begin
    SetString(Secret, P, StrLen(P));
    FreeSecret(P);
  end;
  Result := Secret <> '';
end;

procedure WriteSecret(const Name, Secret: string);
var
  Table: Pointer;
  E: PGError;
begin
  if not Ready then
    raise ECredential.CreateFmt(SCannotKeep, [SNoKeyring]);
  E := nil;
  Table := TableOf(Name);
  Store(@Schema, Table, 'default', PAnsiChar(Name), PAnsiChar(Secret), nil, E);
  FreeTable(Table);
  Complain(E);
end;

procedure DeleteSecret(const Name: string);
var
  Table: Pointer;
  E: PGError;
begin
  if not Ready then
    Exit;
  E := nil;
  Table := TableOf(Name);
  Clear(@Schema, Table, nil, E);
  FreeTable(Table);
  Complain(E);
end;

{$endif}

end.
