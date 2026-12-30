{
  HtmlTlsVerify -- fail-closed server-certificate verification for every https
  request this code base makes through FPC's TFPHTTPClient + OpenSSL.

  FPC 3.2.2's `opensslsockets` handler, left alone, accepts ANY server certificate:
  TSSLSocketHandler.VerifyPeerCert defaults to False (SSL_VERIFY_NONE), the handler
  never loads a trust store (OpenSSL has none of its own on Windows), and it performs
  no hostname check. This unit replaces it, process-wide, with TTlsVerifyHandler,
  which verifies against the OPERATING SYSTEM's trust:

    * Windows: the peer's certificate chain (as received in the handshake) is
      verified by the OS chain engine -- CertGetCertificateChain +
      CertVerifyCertificateChainPolicy(CERT_CHAIN_POLICY_SSL) -- the trust decision
      the OS makes for its own TLS: the user/machine/enterprise ROOT stores,
      on-demand root retrieval (Windows ships only part of its root program locally
      and fetches the rest when a chain needs it), the Disallowed store, validity
      periods and the server-auth usage. OpenSSL only carries the bytes.
      Chain building never fetches a URL the server chose: AIA issuer retrieval is
      disabled, so the server MUST send its intermediates. A first pass runs fully
      offline (cached URL objects only, no root auto-update); only if it fails for
      want of a trusted root does a second pass let Windows fetch the ROOT from its
      configured root-update location (see SystemChainOk).
    * Unix (Linux, FreeBSD, macOS): OpenSSL verifies IN the handshake
      (SSL_VERIFY_PEER, "ssl_server" purpose) against the system CA bundle -- the
      first of the well-known distribution bundle files that exists (Debian/Ubuntu,
      RHEL/Fedora, openSUSE, FreeBSD, macOS). OpenSSL's SSL_CERT_FILE/SSL_CERT_DIR
      environment overrides are deliberately NOT honoured (they would add trust
      silently); the explicit opt-in below is the only way to add trust.
    * Everywhere, the leaf must then match the HOST that was dialled: OpenSSL's
      X509_check_host for DNS names (subjectAltName only -- no subject-CN fallback,
      no partial wildcards) or X509_check_ip_asc for IP literals.
    * Every failure raises ETlsVerifyError ("TLS certificate rejected: <reason>")
      from the socket's connect, i.e. after the handshake but BEFORE any request
      byte (and so any bearer token) is written. There is no switch to turn
      verification off.

  Developer / test opt-in (explicit, HOST-SCOPED, never silent): extra PEM trust
  anchors -- a private dev CA, or one self-signed dev certificate -- can be added
    - programmatically: TlsAddTrustedCertFile('dev-ca.pem', '', err), or
    - by the environment, read once at start-up:
        FOLIO_TLS_TRUST=<file.pem>                 loopback hosts only
        FOLIO_TLS_TRUST=<host>=<file.pem>          exactly that host
      several entries separated by ';'.
  An anchor WITHOUT a host vouches only for loopback -- the URL host must be exactly
  "localhost", a 127.x.x.x literal or "::1", AND the connected peer address must be
  in 127/8; an anchor WITH a host vouches only for that host. So a dev CA
  can never vouch for a production endpoint by accident. The certificates are parsed
  and cached when the anchor is added (the file is not re-read per connection), the
  hostname and validity checks still apply, and on Windows the anchors are evaluated
  by a separate chain engine whose ONLY roots they are, so they never alter the OS
  decision. TlsExtraAnchors lists what is active so a UI can show it.

  The handler is CLIENT-side only: a TLS server in the same process (fphttpserver
  with UseSSL) keeps the inherited Accept behaviour.

  Revocation (CRL/OCSP) is not checked. Proxies are not supported by these callers
  (none sets TFPHTTPClient.Proxy); with a proxy the check would apply to the proxy.

  Copyright (c) 2026 by the HtmlViewerLaz contributors. MIT, see
  LICENSE-HtmlViewerLaz.txt. In PhosphorIDE it differs by one line: BytesOf where
  it had Move, for a compiler that notes it.
}
unit HtmlTlsVerify;

{$ifdef FPC}{$mode objfpc}{$H+}{$endif}
{$packrecords c}

interface

uses
  Classes, SysUtils, ssockets, sslsockets, opensslsockets;

type
  ETlsVerifyError = class(Exception);

  // Called while a non-blocking handshake waits for the socket (AWrite: for it to
  // become writable, else readable). Wait a short while and return True to go on,
  // or False to abandon the handshake (a cancel or a deadline).
  TTlsHandshakeWait = function(AWrite: Boolean): Boolean of object;

  // slice 5b: a certificate chain as received, leaf first (DER).
  TTlsDerList = array of TBytes;

  // slice 5b: decides a received chain in place of the OS check (Windows only: the
  // network broker sends it to the host, whose stores are the user's). Host is the
  // dialled name, PeerLoopback whether the connected address is in 127/8.
  TTlsChainDecider = function(const Chain: TTlsDerList; const Host: string;
    PeerLoopback: Boolean; out AErr: string): Boolean;

  { The process-wide default client TLS handler (installed in initialization). }
  TTlsVerifyHandler = class(TOpenSSLSocketHandler)
  private
    FClientMode: Boolean;
    FVerifyError: string;
    FOnHandshakeWait: TTlsHandshakeWait;
    FHandshakeDeadline: QWord;
    FExpectedHost: string;
    function SlicedHandshake: Boolean;
    function DeadlineWait(AWrite: Boolean): Boolean;
    function DialledHost: string;
    function PeerIsLoopback: Boolean;
    function PrepareContext: Boolean;
    function CheckChain(out AErr: string): Boolean;
    function CheckHostName(out AErr: string): Boolean;
  protected
    function InitContext(NeedCertificate: Boolean): Boolean; override;
  public
    function Connect: Boolean; override;
    // With HandshakeDeadline set, the socket stays non-blocking after the handshake
    // and every read/write waits in deadline-bounded slices (a blocking SSL_read
    // would wait for a whole TLS record, byte by byte, however long a server drips
    // it). Past the deadline they fail (-1). Otherwise the inherited behaviour.
    function Recv(const Buffer; Count: Integer): Integer; override;
    function Send(const Buffer; Count: Integer): Integer; override;
    // Optional. When set, Connect drives the handshake on a socket the caller has
    // made NON-BLOCKING: OpenSSL's WANT_READ / WANT_WRITE go to this callback, so
    // the caller can bound the handshake and cancel it (a blocked recv cannot be
    // interrupted reliably on Windows). The certificate checks are the same.
    property OnHandshakeWait: TTlsHandshakeWait read FOnHandshakeWait write FOnHandshakeWait;
    // Optional, for a caller whose client expects a blocking socket (TFPHTTPClient):
    // an absolute GetTickCount64 deadline for the whole connection. Connect switches
    // the socket to non-blocking and drives the handshake in 100 ms slices; Recv and
    // Send then wait the same way. Nothing a server does -- dripping the handshake
    // or a record, or going silent -- holds the connection past the deadline. 0 =
    // the plain blocking behaviour, as before. Ignored when OnHandshakeWait is set.
    property HandshakeDeadline: QWord read FHandshakeDeadline write FHandshakeDeadline;
    // slice 5b: when set, the host name for SNI and the certificate name check (the
    // network broker speaks over a socket it did not dial, a plain TSocketStream
    // around an adopted descriptor). Otherwise TInetSocket.Host, as before.
    property ExpectedHost: string read FExpectedHost write FExpectedHost;
  end;

  { slice 5b, the tripwire: the default client TLS handler of a Viewer whose network
    goes through the broker. Connect refuses before a byte is sent, so a forgotten
    TFPHTTPClient https path in the Viewer process fails closed. }
  TTripwireTlsHandler = class(TOpenSSLSocketHandler)
  public
    function Connect: Boolean; override;
  end;

  { The plain-socket (http) counterpart under a deadline: non-blocking after the
    TCP connect, every recv/send waited for in 100 ms slices up to Deadline (an
    absolute GetTickCount64), then -1. }
  TDeadlinePlainHandler = class(TSocketHandler)
  private
    function WaitSlice(AWrite: Boolean): Boolean;
  public
    Deadline: QWord;
    function Connect: Boolean; override;
    function Recv(const Buffer; Count: Integer): Integer; override;
    function Send(const Buffer; Count: Integer): Integer; override;
  end;

// Add the certificate(s) of a PEM file as an extra trust anchor for later https
// connections in this process. AHost = '' scopes it to loopback hosts only; else it
// applies to exactly AHost (case-insensitive). The certificates are parsed now and
// cached. Returns False + AErr when the file is missing or holds no parsable
// certificate. Intended for developer / test endpoints.
function TlsAddTrustedCertFile(const APath, AHost: string; out AErr: string): Boolean;

// Parse a FOLIO_TLS_TRUST-style spec ("[host=]file.pem;...") and add each entry.
// Returns the number added; AErrors collects problems ('' = none).
function TlsLoadTrustSpec(const ASpec: string; out AErrors: string): Integer;

// The active extra anchors, as "<scope>: <file>" lines (scope "loopback" or a host).
function TlsExtraAnchors: TStringArray;

// True when some extra anchor applies to AHost.
function TlsAnchorAppliesTo(const AHost: string): Boolean;

// Drop every extra anchor (tests).
procedure TlsClearExtraAnchors;

// localhost, *.localhost, 127.0.0.0/8, ::1.
function TlsHostIsLoopback(const AHost: string): Boolean;

// True when TTlsVerifyHandler is the installed default TFPHTTPClient TLS handler.
// Callers that send credentials check this and refuse (fail closed) if some other
// unit has replaced the default handler.
function TlsVerifyInstalled(out AErr: string): Boolean;

// Diagnostics: certificates in the Windows ROOT store (its locally cached part), or
// on Unix 1 when a system CA bundle file was found (0 = none: every https fails).
function TlsSystemAnchorCount: Integer;

// Problems met while reading FOLIO_TLS_TRUST at start-up ('' = none), for a UI/log.
function TlsEnvAnchorErrors: string;

var
  // slice 5b: set by the network broker on Windows (see TTlsChainDecider).
  TlsChainDecider: TTlsChainDecider = nil;
  // slice 5b: how many times a TTripwireTlsHandler refused (the tripwire test).
  TlsTripwireRefusals: LongInt = 0;

// slice 5b: the host's decision on a chain the broker received (Windows: the OS
// chain engine over the user's stores, then a dev anchor scoped to Host, exactly
// as an in-process connection is decided; elsewhere False). Element 0 is the leaf.
function TlsHostChainDecision(const Chain: TTlsDerList; const Host: string;
  PeerLoopback: Boolean; out AErr: string): Boolean;

// slice 5b: everything the broker needs before its sandbox: OpenSSL loaded, the
// system CA bundle read into memory and its shared store built (POSIX), one context
// warmed. Dev anchors (FOLIO_TLS_TRUST, TlsAddTrustedCertFile) must be added first:
// after this, a connection to a host an anchor covers builds its store from memory,
// never from a file. False + Err when OpenSSL or the bundle is missing.
function TlsPreloadStore(out AErr: string): Boolean;

// slice 5b: make TTripwireTlsHandler the default client TLS handler (the Viewer,
// once its network is the broker's). TlsVerifyInstalled then answers False.
procedure TlsArmTripwire;
function TlsTripwireArmed: Boolean;

// slice 5b: the dev-anchor spec of this process ("host=file;file"), for a broker the
// host spawns; '' when there is none.
function TlsTrustSpecForChild: string;

const
  TLS_TRUST_ENV = 'FOLIO_TLS_TRUST';

implementation

uses
  {$ifdef MSWINDOWS}Windows, WinSock2,{$endif}   // before sockets: its types win
  {$ifdef UNIX}baseunix, unix,{$endif}
  ctypes, dynlibs, sockets, openssl, fpopenssl, base64;

// Switch a socket between blocking and non-blocking (the deadline-bounded handshake).
function SetNonBlocking(H: PtrInt; On: Boolean): Boolean;
{$ifdef UNIX}
var fl: cint;
begin
  fl := fpfcntl(H, F_GETFL);
  if fl < 0 then Exit(False);
  if On then fl := fl or O_NONBLOCK else fl := fl and not O_NONBLOCK;
  Result := fpfcntl(H, F_SETFL, fl) >= 0;
end;
{$else}
var arg: u_long;
begin
  if On then arg := 1 else arg := 0;
  Result := ioctlsocket(TSocket(H), LongInt(FIONBIO), arg) = 0;
end;
{$endif}

type
  TDerList = array of TBytes;

  TFnX509Free        = procedure(x: Pointer); cdecl;
  TFnCheckHost       = function(x: Pointer; chk: PAnsiChar; chklen: csize_t;
                         flags: cuint; peername: PPAnsiChar): cint; cdecl;
  TFnCheckIpAsc      = function(x: Pointer; ipasc: PAnsiChar; flags: cuint): cint; cdecl;
  TFnGetPeerCert     = function(ssl: Pointer): Pointer; cdecl;
  TFnGetVerifyResult = function(ssl: Pointer): clong; cdecl;
  TFnVerifyErrStr    = function(n: clong): PAnsiChar; cdecl;
  TFnGetSslCtx       = function(ssl: Pointer): Pointer; cdecl;
  TFnGetPeerChain    = function(ssl: Pointer): Pointer; cdecl;
  TFnSkNum           = function(sk: Pointer): cint; cdecl;
  TFnSkValue         = function(sk: Pointer; i: cint): Pointer; cdecl;
  TFnI2dX509         = function(x: Pointer; pout: PPByte): cint; cdecl;
  TFnD2iX509         = function(px: PPointer; pin: PPByte; len: clong): Pointer; cdecl;
  TFnCtxGetCertStore = function(ctx: Pointer): Pointer; cdecl;
  TFnStoreAddCert    = function(store, x509: Pointer): cint; cdecl;
  TFnStoreNew        = function: Pointer; cdecl;
  TFnStoreLoadLoc    = function(store: Pointer; afile, adir: PAnsiChar): cint; cdecl;
  TFnCtxSet1Store    = procedure(ctx, store: Pointer); cdecl;

  TAnchor = record
    Path: string;
    Host: string;          // '' = loopback only; else lower-case host
    Ders: TDerList;
  end;

const
  X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS = $4;
  X509_CHECK_FLAG_NEVER_CHECK_SUBJECT  = $20;

var
  ApiLock: TRTLCriticalSection;
  ApiResolved: Boolean = False;
  ApiOk: Boolean = False;
  fX509Free: TFnX509Free;
  fCheckHost: TFnCheckHost;
  fCheckIpAsc: TFnCheckIpAsc;
  fGetPeerCert: TFnGetPeerCert;
  fGetVerifyResult: TFnGetVerifyResult;
  fVerifyErrStr: TFnVerifyErrStr;
  fGetSslCtx: TFnGetSslCtx;
  fGetPeerChain: TFnGetPeerChain;
  fSkNum: TFnSkNum;
  fSkValue: TFnSkValue;
  fI2dX509: TFnI2dX509;
  fD2iX509: TFnD2iX509;
  fCtxGetCertStore: TFnCtxGetCertStore;
  fStoreAddCert: TFnStoreAddCert;
  fStoreNew: TFnStoreNew;
  fStoreLoadLoc: TFnStoreLoadLoc;
  fCtxSet1Store: TFnCtxSet1Store;

  Anchors: array of TAnchor;          // guarded by ApiLock
  EnvErrors: string = '';
  {$ifndef MSWINDOWS}
  SysLoaded: Boolean = False;
  SysBundle: string = '';             // the system CA bundle file in use
  SysStore: Pointer = nil;            // one shared X509_STORE built from it
  SysDers: TDerList = nil;            // slice 5b: the bundle in memory (TlsPreloadStore)
  SysDersLoaded: Boolean = False;
  {$endif}
  TripwireArmed: Boolean = False;

// Resolve the OpenSSL entry points FPC 3.2.2's binding does not expose (or exposes
// under a 1.1-only name). Works for OpenSSL 1.1.x and 3.x.
function ResolveApi: Boolean;

  function Sym(H: TLibHandle; const N: string): Pointer;
  begin
    if H = 0 then Exit(nil);
    Result := GetProcedureAddress(H, N);
  end;

begin
  EnterCriticalSection(ApiLock);
  try
    if not ApiResolved then
    begin
      ApiResolved := True;
      if InitSSLInterface then
      begin
        fGetVerifyResult := TFnGetVerifyResult(Sym(SSLLibHandle, 'SSL_get_verify_result'));
        fGetSslCtx := TFnGetSslCtx(Sym(SSLLibHandle, 'SSL_get_SSL_CTX'));
        fGetPeerChain := TFnGetPeerChain(Sym(SSLLibHandle, 'SSL_get_peer_cert_chain'));
        fCtxGetCertStore := TFnCtxGetCertStore(Sym(SSLLibHandle, 'SSL_CTX_get_cert_store'));
        fCtxSet1Store := TFnCtxSet1Store(Sym(SSLLibHandle, 'SSL_CTX_set1_cert_store'));
        // OpenSSL 3 renamed SSL_get_peer_certificate (a macro there) to
        // SSL_get1_peer_certificate; both return a reference the caller frees.
        fGetPeerCert := TFnGetPeerCert(Sym(SSLLibHandle, 'SSL_get1_peer_certificate'));
        if not Assigned(fGetPeerCert) then
          fGetPeerCert := TFnGetPeerCert(Sym(SSLLibHandle, 'SSL_get_peer_certificate'));
        fX509Free := TFnX509Free(Sym(SSLUtilHandle, 'X509_free'));
        fCheckHost := TFnCheckHost(Sym(SSLUtilHandle, 'X509_check_host'));
        fCheckIpAsc := TFnCheckIpAsc(Sym(SSLUtilHandle, 'X509_check_ip_asc'));
        fVerifyErrStr := TFnVerifyErrStr(Sym(SSLUtilHandle, 'X509_verify_cert_error_string'));
        fSkNum := TFnSkNum(Sym(SSLUtilHandle, 'OPENSSL_sk_num'));
        fSkValue := TFnSkValue(Sym(SSLUtilHandle, 'OPENSSL_sk_value'));
        fI2dX509 := TFnI2dX509(Sym(SSLUtilHandle, 'i2d_X509'));
        fD2iX509 := TFnD2iX509(Sym(SSLUtilHandle, 'd2i_X509'));
        fStoreAddCert := TFnStoreAddCert(Sym(SSLUtilHandle, 'X509_STORE_add_cert'));
        fStoreNew := TFnStoreNew(Sym(SSLUtilHandle, 'X509_STORE_new'));
        fStoreLoadLoc := TFnStoreLoadLoc(Sym(SSLUtilHandle, 'X509_STORE_load_locations'));
        ApiOk := Assigned(fGetVerifyResult) and Assigned(fGetSslCtx) and
          Assigned(fGetPeerCert) and Assigned(fX509Free) and Assigned(fCheckHost) and
          Assigned(fCheckIpAsc) and Assigned(fGetPeerChain) and Assigned(fSkNum) and
          Assigned(fSkValue) and Assigned(fI2dX509) and Assigned(fD2iX509)
          {$ifndef MSWINDOWS} and Assigned(fCtxGetCertStore) and Assigned(fStoreAddCert)
          and Assigned(fStoreNew) and Assigned(fStoreLoadLoc) and Assigned(fCtxSet1Store){$endif};
      end;
    end;
    Result := ApiOk;
  finally
    LeaveCriticalSection(ApiLock);
  end;
end;

function VerifyErrText(vr: clong): string;
begin
  if Assigned(fVerifyErrStr) then Result := string(fVerifyErrStr(vr))
  else Result := 'verify error ' + IntToStr(vr);
end;

// DER of an OpenSSL X509 ('' bytes on failure).
function X509Der(x: Pointer): TBytes;
var
  len: cint;
  p: PByte;
begin
  Result := nil;
  if x = nil then Exit;
  len := fI2dX509(x, nil);
  if len <= 0 then Exit;
  SetLength(Result, len);
  p := @Result[0];
  if fI2dX509(x, @p) <> len then Result := nil;
end;

function SameDer(const A, B: TBytes): Boolean;
begin
  Result := (Length(A) > 0) and (Length(A) = Length(B)) and CompareMem(@A[0], @B[0], Length(A));
end;

// ---- host helpers -------------------------------------------------------------

function NormHost(const H: string): string;
begin
  Result := LowerCase(Trim(H));
  if (Result <> '') and (Result[1] = '[') and (Result[Length(Result)] = ']') then
    Result := Copy(Result, 2, Length(Result) - 2);
  if (Result <> '') and (Result[Length(Result)] = '.') then   // "example.com." == "example.com"
    SetLength(Result, Length(Result) - 1);
end;

function IsIpLiteral(const H: string): Boolean;
var i: Integer;
begin
  if Pos(':', H) > 0 then Exit(True);                // IPv6
  Result := H <> '';
  for i := 1 to Length(H) do
    if not (H[i] in ['0'..'9', '.']) then Exit(False);
end;

// A strict dotted-quad IPv4 literal in 127.0.0.0/8.
function IsLoopbackV4(const H: string): Boolean;
var
  parts: TStringArray;
  i, v: Integer;
begin
  Result := False;
  parts := H.Split(['.']);
  if Length(parts) <> 4 then Exit;
  for i := 0 to 3 do
    if (parts[i] = '') or (Length(parts[i]) > 3) or not TryStrToInt(parts[i], v) or
       (v < 0) or (v > 255) or (IntToStr(v) <> parts[i]) then Exit;
  Result := parts[0] = '127';
end;

// Loopback BY NAME, deliberately narrow: exactly "localhost", a 127/8 literal or
// "::1" -- no "*.localhost", no trailing-dot forms (those go to DNS, which an
// attacker may answer). A host-less anchor additionally requires the connected peer
// address to be loopback (TTlsVerifyHandler.PeerIsLoopback).
function TlsHostIsLoopback(const AHost: string): Boolean;
var h: string;
begin
  h := LowerCase(Trim(AHost));
  if (h <> '') and (h[1] = '[') and (h[Length(h)] = ']') then h := Copy(h, 2, Length(h) - 2);
  Result := (h = 'localhost') or (h = '::1') or IsLoopbackV4(h);
end;

function AnchorCovers(const A: TAnchor; const AHost: string; PeerLoopback: Boolean): Boolean;
begin
  if A.Host = '' then Result := PeerLoopback and TlsHostIsLoopback(AHost)
  else Result := A.Host = NormHost(AHost);
end;

// The DERs of every extra anchor that applies to AHost (PeerLoopback: the connected
// address is in 127/8; pass True only for a UI "would apply" question).
function AnchorDersFor(const AHost: string; PeerLoopback: Boolean): TDerList;
var
  i, j: Integer;
begin
  Result := nil;
  EnterCriticalSection(ApiLock);
  try
    for i := 0 to High(Anchors) do
      if AnchorCovers(Anchors[i], AHost, PeerLoopback) then
        for j := 0 to High(Anchors[i].Ders) do
        begin
          SetLength(Result, Length(Result) + 1);
          Result[High(Result)] := Anchors[i].Ders[j];
        end;
  finally
    LeaveCriticalSection(ApiLock);
  end;
end;

// ---- extra (developer) anchors ---------------------------------------------

function ReadText(const APath: string; out S: string): Boolean;
var sl: TStringList;
begin
  S := '';
  sl := TStringList.Create;
  try
    try
      sl.LoadFromFile(APath);
    except
      Exit(False);
    end;
    S := sl.Text;
    Result := True;
  finally
    sl.Free;
  end;
end;

// Every certificate in a PEM text that OpenSSL parses as an X509, as DER.
function PemCertificates(const Pem: string): TDerList;
const
  B = '-----BEGIN CERTIFICATE-----';
  E = '-----END CERTIFICATE-----';
var
  rest, b64, raw: string;
  p, q: Integer;
  der: TBytes;
  pin: PByte;
  x: Pointer;
begin
  Result := nil;
  rest := Pem;
  repeat
    p := Pos(B, rest);
    if p = 0 then Break;
    rest := Copy(rest, p + Length(B), MaxInt);
    q := Pos(E, rest);
    if q = 0 then Break;
    b64 := Copy(rest, 1, q - 1);
    rest := Copy(rest, q + Length(E), MaxInt);
    b64 := StringReplace(StringReplace(StringReplace(b64, #13, '', [rfReplaceAll]),
      #10, '', [rfReplaceAll]), ' ', '', [rfReplaceAll]);
    raw := DecodeStringBase64(b64);
    if raw = '' then Continue;
    der := BytesOf(raw);
    // Keep only what really parses as a certificate.
    pin := @der[0];
    x := fD2iX509(nil, @pin, Length(der));
    if x = nil then Continue;
    fX509Free(x);
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Copy(der);
  until False;
end;

function TlsAddTrustedCertFile(const APath, AHost: string; out AErr: string): Boolean;
var
  full, txt, h: string;
  ders: TDerList;
  i: Integer;
begin
  AErr := '';
  full := ExpandFileName(Trim(APath));
  h := NormHost(AHost);
  if (Trim(APath) = '') or not FileExists(full) then
  begin AErr := 'trusted certificate file not found: ' + APath; Exit(False); end;
  if not ResolveApi then
  begin AErr := 'OpenSSL is not available to parse ' + full; Exit(False); end;
  if not ReadText(full, txt) then
  begin AErr := 'cannot read ' + full; Exit(False); end;
  ders := PemCertificates(txt);
  if Length(ders) = 0 then
  begin AErr := 'no PEM certificate in ' + full; Exit(False); end;
  EnterCriticalSection(ApiLock);
  try
    for i := 0 to High(Anchors) do
      if (Anchors[i].Path = full) and (Anchors[i].Host = h) then
      begin Anchors[i].Ders := ders; Exit(True); end;
    SetLength(Anchors, Length(Anchors) + 1);
    Anchors[High(Anchors)].Path := full;
    Anchors[High(Anchors)].Host := h;
    Anchors[High(Anchors)].Ders := ders;
  finally
    LeaveCriticalSection(ApiLock);
  end;
  Result := True;
end;

function TlsLoadTrustSpec(const ASpec: string; out AErrors: string): Integer;
var
  parts: TStringArray;
  item, host, path, err: string;
  i, eq: Integer;
begin
  Result := 0;
  AErrors := '';
  parts := ASpec.Split([';']);
  for i := 0 to High(parts) do
  begin
    item := Trim(parts[i]);
    if item = '' then Continue;
    host := '';
    path := item;
    eq := Pos('=', item);
    if eq > 0 then
    begin
      host := Trim(Copy(item, 1, eq - 1));
      path := Trim(Copy(item, eq + 1, MaxInt));
      if host = '' then
      begin AErrors := AErrors + 'empty host in "' + item + '"' + LineEnding; Continue; end;
    end;
    if TlsAddTrustedCertFile(path, host, err) then Inc(Result)
    else AErrors := AErrors + err + LineEnding;
  end;
  AErrors := Trim(AErrors);
end;

function TlsExtraAnchors: TStringArray;
var i: Integer;
begin
  Result := nil;
  EnterCriticalSection(ApiLock);
  try
    SetLength(Result, Length(Anchors));
    for i := 0 to High(Anchors) do
      if Anchors[i].Host = '' then Result[i] := 'loopback: ' + Anchors[i].Path
      else Result[i] := Anchors[i].Host + ': ' + Anchors[i].Path;
  finally
    LeaveCriticalSection(ApiLock);
  end;
end;

function TlsAnchorAppliesTo(const AHost: string): Boolean;
begin
  Result := Length(AnchorDersFor(AHost, True)) > 0;
end;

procedure TlsClearExtraAnchors;
begin
  EnterCriticalSection(ApiLock);
  try
    Anchors := nil;
  finally
    LeaveCriticalSection(ApiLock);
  end;
end;

function TlsEnvAnchorErrors: string;
begin
  Result := Trim(EnvErrors);
end;

function TlsVerifyInstalled(out AErr: string): Boolean;
begin
  AErr := '';
  Result := TSSLSocketHandler.GetDefaultHandlerClass = TTlsVerifyHandler;
  if not Result then
    AErr := 'refused: TLS certificate verification is not installed (another unit replaced the default TLS handler)';
end;

{$ifdef MSWINDOWS}
// ---- Windows: the OS chain engine (crypt32) ------------------------------------

type
  HCERTSTORE = Pointer;
  HCERTCHAINENGINE = Pointer;
  PCCERT_CONTEXT = Pointer;
  PCCERT_CHAIN_CONTEXT = Pointer;

  CERT_ENHKEY_USAGE = record
    cUsageIdentifier: DWORD;
    rgpszUsageIdentifier: PPAnsiChar;
  end;
  CERT_USAGE_MATCH = record
    dwType: DWORD;
    Usage: CERT_ENHKEY_USAGE;
  end;
  CERT_CHAIN_PARA = record
    cbSize: DWORD;
    RequestedUsage: CERT_USAGE_MATCH;
  end;
  CERT_CHAIN_ENGINE_CONFIG = record
    cbSize: DWORD;
    hRestrictedRoot: HCERTSTORE;
    hRestrictedTrust: HCERTSTORE;
    hRestrictedOther: HCERTSTORE;
    cAdditionalStore: DWORD;
    rghAdditionalStore: Pointer;
    dwFlags: DWORD;
    dwUrlRetrievalTimeout: DWORD;
    MaximumCachedCertificates: DWORD;
    CycleDetectionModulus: DWORD;
    hExclusiveRoot: HCERTSTORE;             // Windows 7+
    hExclusiveTrustedPeople: HCERTSTORE;
    dwExclusiveFlags: DWORD;
  end;
  SSL_EXTRA_CERT_CHAIN_POLICY_PARA = record
    cbSize: DWORD;
    dwAuthType: DWORD;
    fdwChecks: DWORD;
    pwszServerName: PWideChar;
  end;
  CERT_CHAIN_POLICY_PARA = record
    cbSize: DWORD;
    dwFlags: DWORD;
    pvExtraPolicyPara: Pointer;
  end;
  CERT_CHAIN_POLICY_STATUS = record
    cbSize: DWORD;
    dwError: DWORD;
    lChainIndex: LongInt;
    lElementIndex: LongInt;
    pvExtraPolicyStatus: Pointer;
  end;

const
  ENCODING = $00010001;                     // X509_ASN_ENCODING or PKCS_7_ASN_ENCODING
  CERT_STORE_PROV_MEMORY = PAnsiChar(2);
  CERT_STORE_ADD_ALWAYS = 4;
  USAGE_MATCH_TYPE_AND = 0;
  CERT_CHAIN_POLICY_SSL = PAnsiChar(4);
  AUTHTYPE_SERVER = 2;
  // The host name is checked once, the same way on every platform, by OpenSSL
  // (CheckHostName); the OS policy is asked about the chain only (no server name is
  // passed, and this flag only suppresses CERT_E_CN_NO_MATCH).
  SECURITY_FLAG_IGNORE_CERT_CN_INVALID = $00001000;
  szOID_PKIX_KP_SERVER_AUTH: PAnsiChar = '1.3.6.1.5.5.7.3.1';

  // Chain building must not reach the network on the PEER's behalf (known issue K2).
  // With default flags the chain engine fetches a missing issuer from the URL in the
  // certificate's AIA extension (WinHTTP/WinINet, system proxy) -- a request outside
  // Folio's gated transport, to an address the server chose (a LAN host, say), made
  // even when the chain is then rejected.
  //   engine flag: only cached URL objects, never the wire, for anything the chain
  //   engine would retrieve (AIA issuers, cross-certificate distribution points, root
  //   auto-update);
  CERT_CHAIN_CACHE_ONLY_URL_RETRIEVAL = $00000004;
  //   per-call flags: no AIA retrieval at all, no root auto-update.
  CERT_CHAIN_DISABLE_AUTH_ROOT_AUTO_UPDATE = $00000100;
  CERT_CHAIN_DISABLE_AIA = $00002000;
  CHAIN_FLAGS_OFFLINE = CERT_CHAIN_DISABLE_AIA or CERT_CHAIN_DISABLE_AUTH_ROOT_AUTO_UPDATE;
  // The second pass (root not in the local store) may only fetch the ROOT, from the
  // fixed root-update location Windows is configured with -- never an AIA URL.
  CHAIN_FLAGS_ROOT_UPDATE = CERT_CHAIN_DISABLE_AIA;
  CERT_TRUST_IS_UNTRUSTED_ROOT = $00000020;
  CERT_TRUST_IS_PARTIAL_CHAIN = $00010000;

function CertOpenSystemStoreW(hProv: PtrUInt; szSubsystemProtocol: PWideChar): HCERTSTORE;
  stdcall; external 'crypt32.dll';
function CertOpenStore(lpszStoreProvider: PAnsiChar; dwEncodingType: DWORD;
  hCryptProv: PtrUInt; dwFlags: DWORD; pvPara: Pointer): HCERTSTORE;
  stdcall; external 'crypt32.dll';
function CertCloseStore(hCertStore: HCERTSTORE; dwFlags: DWORD): BOOL;
  stdcall; external 'crypt32.dll';
function CertEnumCertificatesInStore(hCertStore: HCERTSTORE;
  pPrevCertContext: PCCERT_CONTEXT): PCCERT_CONTEXT; stdcall; external 'crypt32.dll';
function CertAddEncodedCertificateToStore(hCertStore: HCERTSTORE; dwCertEncodingType: DWORD;
  pbCertEncoded: PByte; cbCertEncoded: DWORD; dwAddDisposition: DWORD;
  ppCertContext: Pointer): BOOL; stdcall; external 'crypt32.dll';
function CertCreateCertificateContext(dwCertEncodingType: DWORD; pbCertEncoded: PByte;
  cbCertEncoded: DWORD): PCCERT_CONTEXT; stdcall; external 'crypt32.dll';
function CertFreeCertificateContext(pCertContext: PCCERT_CONTEXT): BOOL;
  stdcall; external 'crypt32.dll';
function CertGetCertificateChain(hChainEngine: HCERTCHAINENGINE; pCertContext: PCCERT_CONTEXT;
  pTime: Pointer; hAdditionalStore: HCERTSTORE; var pChainPara: CERT_CHAIN_PARA;
  dwFlags: DWORD; pvReserved: Pointer; out ppChainContext: PCCERT_CHAIN_CONTEXT): BOOL;
  stdcall; external 'crypt32.dll';
procedure CertFreeCertificateChain(pChainContext: PCCERT_CHAIN_CONTEXT);
  stdcall; external 'crypt32.dll';
function CertVerifyCertificateChainPolicy(pszPolicyOID: PAnsiChar;
  pChainContext: PCCERT_CHAIN_CONTEXT; var pPolicyPara: CERT_CHAIN_POLICY_PARA;
  var pPolicyStatus: CERT_CHAIN_POLICY_STATUS): BOOL; stdcall; external 'crypt32.dll';
function CertCreateCertificateChainEngine(var pConfig: CERT_CHAIN_ENGINE_CONFIG;
  out phChainEngine: HCERTCHAINENGINE): BOOL; stdcall; external 'crypt32.dll';
procedure CertFreeCertificateChainEngine(hChainEngine: HCERTCHAINENGINE);
  stdcall; external 'crypt32.dll';

function TlsSystemAnchorCount: Integer;
var
  store: HCERTSTORE;
  ctx: PCCERT_CONTEXT;
begin
  Result := 0;
  store := CertOpenSystemStoreW(0, 'ROOT');
  if store = nil then Exit;
  ctx := nil;
  repeat
    ctx := CertEnumCertificatesInStore(store, ctx);
    if ctx <> nil then Inc(Result);
  until ctx = nil;
  CertCloseStore(store, 0);
end;

// Ask an OS chain engine (nil = the system default) whether Chain[0] chains to a
// trusted root for server authentication. Chain[1..] are offered as intermediates --
// the ONLY intermediates: AIA retrieval is always disabled (Flags), so a server that
// does not send its intermediates fails. RootMissing reports that the chain failed
// ONLY for want of a trusted root (untrusted root / partial chain, no other error).
function OsChainOk(Engine: HCERTCHAINENGINE; const Chain: TDerList; Flags: DWORD;
  out AErr: string; out RootMissing: Boolean): Boolean;
const
  ROOT_ERRS = CERT_TRUST_IS_UNTRUSTED_ROOT or CERT_TRUST_IS_PARTIAL_CHAIN;
var
  trustErr: DWORD;
  mem: HCERTSTORE;
  leaf: PCCERT_CONTEXT;
  chainCtx: PCCERT_CHAIN_CONTEXT;
  para: CERT_CHAIN_PARA;
  usage: PAnsiChar;
  sslPara: SSL_EXTRA_CERT_CHAIN_POLICY_PARA;
  polPara: CERT_CHAIN_POLICY_PARA;
  status: CERT_CHAIN_POLICY_STATUS;
  i: Integer;
begin
  Result := False;
  RootMissing := False;
  AErr := 'the server presented no certificate';
  // AIA retrieval must be off whatever the caller passes (K2).
  if (Flags and CERT_CHAIN_DISABLE_AIA) = 0 then
  begin AErr := 'internal: chain flags allow AIA retrieval'; Exit; end;
  if Length(Chain) = 0 then Exit;
  mem := CertOpenStore(CERT_STORE_PROV_MEMORY, 0, 0, 0, nil);
  if mem = nil then begin AErr := 'cannot open a certificate store'; Exit; end;
  leaf := nil;
  chainCtx := nil;
  try
    for i := 1 to High(Chain) do
      CertAddEncodedCertificateToStore(mem, ENCODING, @Chain[i][0], Length(Chain[i]),
        CERT_STORE_ADD_ALWAYS, nil);
    leaf := CertCreateCertificateContext(ENCODING, @Chain[0][0], Length(Chain[0]));
    if leaf = nil then begin AErr := 'unparsable server certificate'; Exit; end;

    FillChar(para, SizeOf(para), 0);
    para.cbSize := SizeOf(para);
    usage := szOID_PKIX_KP_SERVER_AUTH;
    para.RequestedUsage.dwType := USAGE_MATCH_TYPE_AND;
    para.RequestedUsage.Usage.cUsageIdentifier := 1;
    para.RequestedUsage.Usage.rgpszUsageIdentifier := @usage;
    if not CertGetCertificateChain(Engine, leaf, nil, mem, para, Flags, nil, chainCtx) then
    begin AErr := 'certificate chain could not be built: ' + SysErrorMessage(GetLastError); Exit; end;
    // CERT_CHAIN_CONTEXT: cbSize, then TrustStatus.dwErrorStatus.
    trustErr := PDWORD(PByte(chainCtx) + SizeOf(DWORD))^;
    RootMissing := ((trustErr and ROOT_ERRS) <> 0) and ((trustErr and not ROOT_ERRS) = 0);

    FillChar(sslPara, SizeOf(sslPara), 0);
    sslPara.cbSize := SizeOf(sslPara);
    sslPara.dwAuthType := AUTHTYPE_SERVER;
    sslPara.fdwChecks := SECURITY_FLAG_IGNORE_CERT_CN_INVALID;
    FillChar(polPara, SizeOf(polPara), 0);
    polPara.cbSize := SizeOf(polPara);
    polPara.pvExtraPolicyPara := @sslPara;
    FillChar(status, SizeOf(status), 0);
    status.cbSize := SizeOf(status);
    if not CertVerifyCertificateChainPolicy(CERT_CHAIN_POLICY_SSL, chainCtx, polPara, status) then
    begin AErr := 'certificate policy check failed: ' + SysErrorMessage(GetLastError); Exit; end;
    if status.dwError <> 0 then
    begin
      AErr := Trim(SysErrorMessage(status.dwError)) + Format(' (0x%.8x)', [status.dwError]);
      Exit;
    end;
    AErr := '';
    Result := True;
  finally
    if chainCtx <> nil then CertFreeCertificateChain(chainCtx);
    if leaf <> nil then CertFreeCertificateContext(leaf);
    CertCloseStore(mem, 0);
  end;
end;

var
  OfflineEngine: HCERTCHAINENGINE = nil;   // guarded by ApiLock; lives until exit
  OfflineEngineTried: Boolean = False;

// A chain engine over the normal system stores (ROOT, CA, Disallowed, enterprise)
// that never goes to the wire: only cached URL objects.
function GetOfflineEngine: HCERTCHAINENGINE;
var cfg: CERT_CHAIN_ENGINE_CONFIG;
begin
  EnterCriticalSection(ApiLock);
  try
    if not OfflineEngineTried then
    begin
      OfflineEngineTried := True;
      FillChar(cfg, SizeOf(cfg), 0);
      cfg.cbSize := SizeOf(cfg);
      cfg.dwFlags := CERT_CHAIN_CACHE_ONLY_URL_RETRIEVAL;
      if not CertCreateCertificateChainEngine(cfg, OfflineEngine) then OfflineEngine := nil;
    end;
    Result := OfflineEngine;
  finally
    LeaveCriticalSection(ApiLock);
  end;
end;

// The OS decision, in two passes, neither of which can fetch an AIA URL:
//   1. fully offline: the offline engine, no AIA, no root auto-update. A server that
//      sends its intermediates and chains to a root already in the local store (the
//      normal case) is decided here without any network traffic.
//   2. only when pass 1 failed for want of a trusted root and nothing else, and
//      AllowRootUpdate (no dev anchor covers the host): the system engine with AIA
//      still disabled but root auto-update allowed. Windows ships only part of its
//      root program locally and fetches the rest on demand, from the root-update
//      location the OS is configured with (Windows Update, or the enterprise's own),
//      never from a URL the server chose. Administrators who disable root
//      auto-update by policy make this pass offline too.
function SystemChainOk(const Chain: TDerList; AllowRootUpdate: Boolean;
  out AErr: string): Boolean;
var
  engine: HCERTCHAINENGINE;
  rootMissing, dummy: Boolean;
begin
  engine := GetOfflineEngine;
  if engine = nil then
  begin AErr := 'cannot create an offline certificate chain engine'; Exit(False); end;
  Result := OsChainOk(engine, Chain, CHAIN_FLAGS_OFFLINE, AErr, rootMissing);
  if Result or not rootMissing or not AllowRootUpdate then Exit;
  Result := OsChainOk(nil, Chain, CHAIN_FLAGS_ROOT_UPDATE, AErr, dummy);
end;

// The developer opt-in: a private chain engine whose ONLY roots are the extra
// anchors scoped to this host, so they never alter the OS decision.
function ExtraAnchorsChainOk(const AHost: string; PeerLoopback: Boolean;
  const Chain: TDerList; var AErr: string): Boolean;
var
  ders: TDerList;
  roots: HCERTSTORE;
  cfg: CERT_CHAIN_ENGINE_CONFIG;
  engine: HCERTCHAINENGINE;
  i, added: Integer;
  err: string;
  dummy: Boolean;
begin
  Result := False;
  ders := AnchorDersFor(AHost, PeerLoopback);
  if Length(ders) = 0 then Exit;
  roots := CertOpenStore(CERT_STORE_PROV_MEMORY, 0, 0, 0, nil);
  if roots = nil then Exit;
  try
    added := 0;
    for i := 0 to High(ders) do
      if CertAddEncodedCertificateToStore(roots, ENCODING, @ders[i][0], Length(ders[i]),
           CERT_STORE_ADD_ALWAYS, nil) then Inc(added);
    if added = 0 then Exit;
    FillChar(cfg, SizeOf(cfg), 0);
    cfg.cbSize := SizeOf(cfg);
    cfg.hExclusiveRoot := roots;
    cfg.dwFlags := CERT_CHAIN_CACHE_ONLY_URL_RETRIEVAL;
    if not CertCreateCertificateChainEngine(cfg, engine) then Exit;
    try
      Result := OsChainOk(engine, Chain, CHAIN_FLAGS_OFFLINE, err, dummy);
      // A dev anchor covers this host: its verdict is the meaningful one.
      if not Result then AErr := err + ' [dev anchor]';
    finally
      CertFreeCertificateChainEngine(engine);
    end;
  finally
    CertCloseStore(roots, 0);
  end;
end;

{$else}
// ---- Unix: OpenSSL against the system CA bundle --------------------------------

const
  UnixCaFiles: array[0..7] of string = (
    '/etc/ssl/certs/ca-certificates.crt',                 // Debian, Ubuntu, Arch, Alpine
    '/etc/pki/tls/certs/ca-bundle.crt',                   // RHEL, Fedora, CentOS
    '/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem',  // RHEL 7+
    '/etc/ssl/ca-bundle.pem',                             // openSUSE
    '/usr/local/share/certs/ca-root-nss.crt',             // FreeBSD ca_root_nss
    '/etc/ssl/cert.pem',                                  // FreeBSD base, macOS, OpenBSD
    '/usr/local/etc/ssl/cert.pem',                        // FreeBSD ports
    '/etc/ssl/certs/ca-bundle.crt');

// Find the system bundle (first that exists) and build ONE shared X509_STORE from it.
procedure EnsureSystemAnchors;
var i: Integer;
begin
  if not ResolveApi then Exit;
  EnterCriticalSection(ApiLock);
  try
    if not SysLoaded then
    begin
      SysLoaded := True;
      for i := Low(UnixCaFiles) to High(UnixCaFiles) do
        if FileExists(UnixCaFiles[i]) then begin SysBundle := UnixCaFiles[i]; Break; end;
      if SysBundle <> '' then
      begin
        SysStore := fStoreNew();
        if (SysStore <> nil) and
           (fStoreLoadLoc(SysStore, PAnsiChar(AnsiString(SysBundle)), nil) <> 1) then
          SysStore := nil;      // (leaked on purpose: unusable, never shared)
      end;
    end;
  finally
    LeaveCriticalSection(ApiLock);
  end;
end;

function TlsSystemAnchorCount: Integer;
begin
  EnsureSystemAnchors;
  if SysStore <> nil then Result := 1 else Result := 0;
end;
{$endif}

// ---- the handler ------------------------------------------------------------

function TTlsVerifyHandler.DialledHost: string;
begin
  Result := '';
  if FExpectedHost <> '' then Exit(NormHost(FExpectedHost));
  if Socket is TInetSocket then Result := NormHost(TInetSocket(Socket).Host);
end;

// The address actually connected to is in 127.0.0.0/8 (FPC 3.2.2 sockets are IPv4).
function TTlsVerifyHandler.PeerIsLoopback: Boolean;
var a: TSockAddr;
begin
  Result := False;
  if not (Socket is TSocketStream) then Exit;
  try
    a := TSocketStream(Socket).RemoteAddress;
  except
    Exit;
  end;
  Result := (a.sin_family = AF_INET) and (a.sin_addr.s_bytes[1] = 127);
end;

// Configure the freshly created context. FPC keeps the context private; reach it
// through the public SSL object. Unix: install the trust store that the
// in-handshake SSL_VERIFY_PEER check uses -- the shared system store, or, when a
// dev anchor is scoped to this host, a per-connection copy plus those anchors.
function TTlsVerifyHandler.PrepareContext: Boolean;
{$ifndef MSWINDOWS}
var
  ctx, store, x: Pointer;
  ders: TDerList;
  pin: PByte;
  i: Integer;
{$endif}
begin
  Result := False;
  if (SSL = nil) or not ResolveApi then Exit;
  {$ifdef MSWINDOWS}
  Result := True;            // the chain is judged by the OS after the handshake
  {$else}
  ctx := fGetSslCtx(SSL.SSL);
  if ctx = nil then Exit;
  EnsureSystemAnchors;
  ders := AnchorDersFor(DialledHost, PeerIsLoopback);
  if Length(ders) = 0 then
  begin
    if SysStore = nil then Exit(True);   // no trust at all: the handshake will fail
    fCtxSet1Store(ctx, SysStore);        // shared, reference-counted by OpenSSL
    Exit(True);
  end;
  // Dev anchors apply to this host: the context's own (fresh, per connection) store
  // gets the system bundle plus the cached anchor certificates.
  store := fCtxGetCertStore(ctx);
  if store = nil then Exit;
  if SysDersLoaded then
  begin
    // preloaded (slice 5b, the broker in its sandbox): the bundle from memory
    for i := 0 to High(SysDers) do
    begin
      pin := @SysDers[i][0];
      x := fD2iX509(nil, @pin, Length(SysDers[i]));
      if x <> nil then
      begin
        fStoreAddCert(store, x);
        fX509Free(x);
      end;
    end;
  end
  else if SysBundle <> '' then fStoreLoadLoc(store, PAnsiChar(AnsiString(SysBundle)), nil);
  for i := 0 to High(ders) do
  begin
    pin := @ders[i][0];
    x := fD2iX509(nil, @pin, Length(ders[i]));
    if x <> nil then
    begin
      fStoreAddCert(store, x);
      fX509Free(x);
    end;
  end;
  Result := True;
  {$endif}
end;

function TTlsVerifyHandler.InitContext(NeedCertificate: Boolean): Boolean;
begin
  if FClientMode then
    // Unix: SSL_VERIFY_PEER, so OpenSSL aborts the handshake on a bad chain.
    // Windows: OpenSSL has no usable trust store, so the handshake only carries the
    // chain and CheckChain hands it to the OS before Connect returns.
    VerifyPeerCert := {$ifdef MSWINDOWS}False{$else}True{$endif};
  Result := inherited InitContext(NeedCertificate);
  if Result and FClientMode and not PrepareContext then
  begin
    FVerifyError := 'TLS verification unavailable (OpenSSL entry points not found)';
    Result := False;
  end;
end;

function TTlsVerifyHandler.CheckChain(out AErr: string): Boolean;
var
  chain: TDerList;
  sk, x: Pointer;
  i, n: Integer;
  {$ifndef MSWINDOWS}vr: clong;{$endif}
begin
  Result := False;
  AErr := '';
  if (SSL = nil) or not ResolveApi then
  begin AErr := 'TLS verification unavailable'; Exit; end;

  // The received chain, leaf first. Element 0 MUST be the very certificate the host
  // name is checked against (SSL_get1_peer_certificate) -- otherwise refuse.
  chain := nil;
  sk := fGetPeerChain(SSL.SSL);
  if sk <> nil then
  begin
    n := fSkNum(sk);
    SetLength(chain, n);
    for i := 0 to n - 1 do
    begin
      chain[i] := X509Der(fSkValue(sk, i));
      if Length(chain[i]) = 0 then
      begin AErr := 'unreadable certificate in the server chain'; Exit; end;
    end;
  end;
  if Length(chain) = 0 then begin AErr := 'the server presented no certificate'; Exit; end;
  x := fGetPeerCert(SSL.SSL);
  try
    if not SameDer(X509Der(x), chain[0]) then
    begin AErr := 'the server chain does not start with its certificate'; Exit; end;
  finally
    if x <> nil then fX509Free(x);
  end;

  {$ifdef MSWINDOWS}
  // slice 5b: the network broker hands the chain to the host, which decides it
  // against the user's stores exactly as below.
  if Assigned(TlsChainDecider) then
  begin
    Result := TlsChainDecider(TTlsDerList(chain), DialledHost, PeerIsLoopback, AErr);
    Exit;
  end;
  // A host covered by a dev anchor is a development endpoint: decide it offline
  // (no root-update lookup, no retrieval timeout on an air-gapped box).
  if SystemChainOk(chain, Length(AnchorDersFor(DialledHost, PeerIsLoopback)) = 0, AErr) then
    Exit(True);
  // Not trusted by the OS: an explicit dev anchor scoped to this host may vouch for it.
  if ExtraAnchorsChainOk(DialledHost, PeerIsLoopback, chain, AErr) then begin AErr := ''; Exit(True); end;
  {$else}
  // The handshake already enforced this; re-read it so a handler change can never
  // turn it into a silent accept.
  vr := fGetVerifyResult(SSL.SSL);
  if vr <> X509_V_OK then begin AErr := VerifyErrText(vr); Exit; end;
  Result := True;
  {$endif}
end;

function TTlsVerifyHandler.CheckHostName(out AErr: string): Boolean;
var
  x: Pointer;
  host: AnsiString;
  rc: cint;
begin
  Result := False;
  AErr := '';
  host := AnsiString(DialledHost);
  if host = '' then
  begin AErr := 'no host to verify the certificate against'; Exit; end;
  x := fGetPeerCert(SSL.SSL);
  if x = nil then
  begin AErr := 'the server presented no certificate'; Exit; end;
  try
    if IsIpLiteral(string(host)) then
      rc := fCheckIpAsc(x, PAnsiChar(host), 0)
    else
      rc := fCheckHost(x, PAnsiChar(host), Length(host),
        X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS or X509_CHECK_FLAG_NEVER_CHECK_SUBJECT, nil);
  finally
    fX509Free(x);
  end;
  if rc <> 1 then
  begin
    AErr := Format('certificate does not match host "%s"', [string(host)]);
    Exit;
  end;
  Result := True;
end;

// TOpenSSLSocketHandler.Connect, step for step, except that SSL_connect is
// repeated while OpenSSL wants to wait, and the waiting is the caller's.
function TTlsVerifyHandler.SlicedHandshake: Boolean;
var r, e: Integer;
begin
  Result := False;
  if not InitContext(False) then Exit;
  if (SSL = nil) or (SSL.SetFd(Socket.Handle) < 1) then Exit;
  if SendHostAsSNI and (FExpectedHost <> '') then
    SSL.Ctrl(SSL_CTRL_SET_TLSEXT_HOSTNAME, TLSEXT_NAMETYPE_host_name,
      PAnsiChar(AnsiString(FExpectedHost)))
  else if SendHostAsSNI and (Socket is TInetSocket) then
    SSL.Ctrl(SSL_CTRL_SET_TLSEXT_HOSTNAME, TLSEXT_NAMETYPE_host_name,
      PAnsiChar(AnsiString(TInetSocket(Socket).Host)));
  repeat
    ErrClearError;
    r := SSL.Connect;
    if r >= 1 then Break;
    e := SSL.GetError(r);
    if e = SSL_ERROR_WANT_READ then
    begin
      if not FOnHandshakeWait(False) then Exit;
    end
    else if e = SSL_ERROR_WANT_WRITE then
    begin
      if not FOnHandshakeWait(True) then Exit;
    end
    else
      Exit;
  until False;
  Result := DoVerifyCert;
  if Result then SetSSLActive(True);
end;

// One slice of a deadline-bounded handshake: wait up to 100 ms (never past the
// deadline) for the socket; False once the deadline has passed.
function TTlsVerifyHandler.DeadlineWait(AWrite: Boolean): Boolean;
var
  fds: TFDSet;
  tv: TTimeVal;
  left: QWord;
  h: PtrInt;
begin
  if GetTickCount64 >= FHandshakeDeadline then Exit(False);
  left := FHandshakeDeadline - GetTickCount64;
  if left > 100 then left := 100;
  tv.tv_sec := 0;
  tv.tv_usec := left * 1000;
  h := Socket.Handle;
  {$ifdef UNIX}
  fpFD_ZERO(fds);
  if fpFD_SET(h, fds) < 0 then Exit(False);          // fd beyond FD_SETSIZE
  if AWrite then fpSelect(h + 1, nil, @fds, nil, @tv)
  else fpSelect(h + 1, @fds, nil, nil, @tv);
  {$else}
  fds.fd_count := 1;
  fds.fd_array[0] := h;
  if AWrite then select(h + 1, nil, @fds, nil, @tv)
  else select(h + 1, @fds, nil, nil, @tv);
  {$endif}
  Result := GetTickCount64 < FHandshakeDeadline;
end;

function TTlsVerifyHandler.Recv(const Buffer; Count: Integer): Integer;
var e: Integer;
begin
  if FHandshakeDeadline = 0 then Exit(inherited Recv(Buffer, Count));
  repeat
    ErrClearError;
    Result := SSL.Read(@Buffer, Count);
    if Result > 0 then Exit;
    e := SSL.GetError(Result);
    if e = SSL_ERROR_ZERO_RETURN then Exit(0);
    if e = SSL_ERROR_WANT_READ then
    begin
      if not DeadlineWait(False) then Exit(-1);
    end
    else if e = SSL_ERROR_WANT_WRITE then
    begin
      if not DeadlineWait(True) then Exit(-1);
    end
    else
      // any other outcome exactly as the inherited handler reports it: an EOF
      // without close_notify is SSL_read's 0 (the end of a close-delimited body),
      // a real error is -1
      Exit;
  until False;
end;

function TTlsVerifyHandler.Send(const Buffer; Count: Integer): Integer;
var e: Integer;
begin
  if FHandshakeDeadline = 0 then Exit(inherited Send(Buffer, Count));
  repeat
    ErrClearError;
    Result := SSL.Write(@Buffer, Count);
    if Result > 0 then Exit;
    e := SSL.GetError(Result);
    if e = SSL_ERROR_ZERO_RETURN then Exit(0);
    if e = SSL_ERROR_WANT_WRITE then
    begin
      if not DeadlineWait(True) then Exit(-1);
    end
    else if e = SSL_ERROR_WANT_READ then
    begin
      if not DeadlineWait(False) then Exit(-1);
    end
    else
      Exit;                    // as the inherited handler reports it
  until False;
end;

// ---- the plain handler under a deadline ------------------------------------

function WaitSocketSlice(H: PtrInt; Deadline: QWord; AWrite: Boolean): Boolean;
var
  fds: TFDSet;
  tv: TTimeVal;
  left: QWord;
begin
  if GetTickCount64 >= Deadline then Exit(False);
  left := Deadline - GetTickCount64;
  if left > 100 then left := 100;
  tv.tv_sec := 0;
  tv.tv_usec := left * 1000;
  {$ifdef UNIX}
  fpFD_ZERO(fds);
  if fpFD_SET(H, fds) < 0 then Exit(False);
  if AWrite then fpSelect(H + 1, nil, @fds, nil, @tv)
  else fpSelect(H + 1, @fds, nil, nil, @tv);
  {$else}
  fds.fd_count := 1;
  fds.fd_array[0] := H;
  if AWrite then select(H + 1, nil, @fds, nil, @tv)
  else select(H + 1, @fds, nil, nil, @tv);
  {$endif}
  Result := GetTickCount64 < Deadline;
end;

function WouldBlock(Err: Integer): Boolean;
begin
  {$ifdef UNIX}
  Result := (Err = ESysEAGAIN) or (Err = ESysEWOULDBLOCK) or (Err = ESysEINTR);
  {$else}
  Result := Err = WSAEWOULDBLOCK;
  {$endif}
end;

function TDeadlinePlainHandler.WaitSlice(AWrite: Boolean): Boolean;
begin
  Result := WaitSocketSlice(Socket.Handle, Deadline, AWrite);
end;

function TDeadlinePlainHandler.Connect: Boolean;
begin
  Result := inherited Connect;
  if Result and (Deadline > 0) then Result := SetNonBlocking(Socket.Handle, True);
end;

function TDeadlinePlainHandler.Recv(const Buffer; Count: Integer): Integer;
var err: Integer;
begin
  if Deadline = 0 then Exit(inherited Recv(Buffer, Count));
  repeat
    Result := fprecv(Socket.Handle, @Buffer, Count, 0);
    if Result >= 0 then Exit;
    err := SocketError;
    if not WouldBlock(err) then Exit(-1);
    if not WaitSlice(False) then Exit(-1);
  until False;
end;

function TDeadlinePlainHandler.Send(const Buffer; Count: Integer): Integer;
var err: Integer;
begin
  if Deadline = 0 then Exit(inherited Send(Buffer, Count));
  repeat
    Result := fpsend(Socket.Handle, @Buffer, Count, 0);
    if Result >= 0 then Exit;
    err := SocketError;
    if not WouldBlock(err) then Exit(-1);
    if not WaitSlice(True) then Exit(-1);
  until False;
end;

function TTlsVerifyHandler.Connect: Boolean;
var
  err: string;
  {$ifndef MSWINDOWS}vr: clong;{$endif}
begin
  FClientMode := True;
  FVerifyError := '';
  if Assigned(FOnHandshakeWait) then
    Result := SlicedHandshake        // the same steps, waits handed to the caller
  else if FHandshakeDeadline > 0 then
  begin
    // the caller keeps a blocking socket: non-blocking for the handshake only
    if not SetNonBlocking(Socket.Handle, True) then Exit(False);
    FOnHandshakeWait := @DeadlineWait;
    try
      Result := SlicedHandshake;
    finally
      FOnHandshakeWait := nil;
      // the socket STAYS non-blocking: Recv/Send wait in deadline slices too
      if not Result then SetNonBlocking(Socket.Handle, False);
    end;
  end
  else
    Result := inherited Connect;     // InitContext(False) + handshake + DoVerifyCert
  if not Result then
  begin
    // The handshake (or context set-up) failed. Name it a CERTIFICATE failure only
    // when it was one -- other TLS failures surface as ordinary socket errors.
    err := FVerifyError;
    {$ifndef MSWINDOWS}
    // Unix verifies in the handshake: a non-OK verify result is the reason.
    if (err = '') and (SSL <> nil) and ResolveApi then
    begin
      vr := fGetVerifyResult(SSL.SSL);
      if vr <> X509_V_OK then err := VerifyErrText(vr);
    end;
    {$endif}
    if err <> '' then
      raise ETlsVerifyError.Create('TLS certificate rejected: ' + err);
    Exit;
  end;
  // Handshake done, nothing sent yet: judge the chain, then the host name. (A
  // broker with a chain decider checks the name first, so a wrong name never costs
  // the host a chain decision.)
  if Assigned(TlsChainDecider) and not CheckHostName(err) then
  begin
    Result := False;
    raise ETlsVerifyError.Create('TLS certificate rejected: ' + err);
  end;
  if not CheckChain(err) or not CheckHostName(err) then
  begin
    Result := False;
    raise ETlsVerifyError.Create('TLS certificate rejected: ' + err);
  end;
end;

function TTripwireTlsHandler.Connect: Boolean;
begin
  InterLockedIncrement(TlsTripwireRefusals);
  raise ETlsVerifyError.Create('refused: in-process TLS refused by the Viewer (tripwire)');
  Result := False;
end;

procedure TlsArmTripwire;
begin
  TripwireArmed := True;
  TSSLSocketHandler.SetDefaultHandlerClass(TTripwireTlsHandler);
end;

function TlsTripwireArmed: Boolean;
begin
  Result := TripwireArmed;
end;

function TlsHostChainDecision(const Chain: TTlsDerList; const Host: string;
  PeerLoopback: Boolean; out AErr: string): Boolean;
begin
  Result := False;
  AErr := '';
  {$ifdef MSWINDOWS}
  if not ResolveApi then begin AErr := 'TLS verification unavailable'; Exit; end;
  if Length(Chain) = 0 then begin AErr := 'the server presented no certificate'; Exit; end;
  if SystemChainOk(TDerList(Chain), Length(AnchorDersFor(NormHost(Host), PeerLoopback)) = 0, AErr) then
    Exit(True);
  if ExtraAnchorsChainOk(NormHost(Host), PeerLoopback, TDerList(Chain), AErr) then
  begin AErr := ''; Exit(True); end;
  {$else}
  AErr := 'the chain is decided in the handshake on this platform';
  {$endif}
end;

type
  TWarmHandler = class(TTlsVerifyHandler)
  public
    function Warm: Boolean;
  end;

function TWarmHandler.Warm: Boolean;
begin
  FClientMode := True;
  Result := InitContext(False);
end;

function TlsPreloadStore(out AErr: string): Boolean;
var h: TWarmHandler; {$ifndef MSWINDOWS}txt: string;{$endif}
begin
  Result := False;
  AErr := '';
  if not InitSSLInterface then begin AErr := 'OpenSSL is not loadable'; Exit; end;
  if not ResolveApi then begin AErr := 'OpenSSL entry points not found'; Exit; end;
  {$ifndef MSWINDOWS}
  EnsureSystemAnchors;
  if SysStore = nil then begin AErr := 'no system CA bundle'; Exit; end;
  EnterCriticalSection(ApiLock);
  try
    if not SysDersLoaded and ReadText(SysBundle, txt) then
    begin
      SysDers := PemCertificates(txt);
      SysDersLoaded := Length(SysDers) > 0;
    end;
  finally
    LeaveCriticalSection(ApiLock);
  end;
  if not SysDersLoaded then begin AErr := 'the system CA bundle holds no certificate'; Exit; end;
  {$endif}
  // OpenSSL 3 reads its configuration and loads providers on the first context:
  // do it while files can still be opened.
  h := TWarmHandler.Create;
  try
    if not h.Warm then begin AErr := 'cannot create a TLS context'; Exit; end;
  finally
    h.Free;
  end;
  Result := True;
end;

function TlsTrustSpecForChild: string;
var i: Integer;
begin
  Result := '';
  EnterCriticalSection(ApiLock);
  try
    for i := 0 to High(Anchors) do
    begin
      if Result <> '' then Result := Result + ';';
      if Anchors[i].Host <> '' then Result := Result + Anchors[i].Host + '=';
      Result := Result + Anchors[i].Path;
    end;
  finally
    LeaveCriticalSection(ApiLock);
  end;
end;

procedure LoadEnvAnchors;
var v: string;
begin
  v := SysUtils.GetEnvironmentVariable(TLS_TRUST_ENV);
  if Trim(v) = '' then Exit;
  TlsLoadTrustSpec(v, EnvErrors);
end;

// FPC 3.2.2's openssl unit probes `libssl.so`, then `.so.1.1`, `.so.1.0.x`, ... but
// never `.so.3`. A distro with only OpenSSL 3 runtime libraries (e.g. a clean
// Ubuntu 24.04+/26.04 without libssl-dev, which is what provides the unversioned
// `libssl.so` link) would then fail to load OpenSSL at all, and every https fetch
// would be refused (fail closed). Insert '.3' right after the unversioned name, so
// a system OpenSSL 3 is preferred over a leftover 1.1. A no-op when the running
// FPC already lists it, and on Windows (explicit DLL names).
//
// macOS has no system OpenSSL: the unit would try bare names (dyld does not search
// Homebrew's folders) after macOS's private LibreSSL. Folio's OpenSSL 3 is the first
// folder holding libssl.3.dylib among: the app bundle's Contents/Frameworks, then
// Homebrew (Apple silicon, then Intel), then MacPorts. The libraries are named by
// full path, and LibreSSL is not tried. With none of them, the unit's own search
// stands (and HTTPS is refused when it finds nothing: fail closed).
procedure EnsureOpenSsl3Names;
{$if defined(DARWIN)}
var d, exeDir: string;
begin
  exeDir := ExtractFilePath(ParamStr(0));
  for d in TStringArray.Create(
      IncludeTrailingPathDelimiter(ExpandFileName(exeDir + '../Frameworks')),
      '/opt/homebrew/opt/openssl@3/lib/', '/usr/local/opt/openssl@3/lib/', '/opt/local/lib/') do
    if FileExists(d + 'libssl.3.dylib') and FileExists(d + 'libcrypto.3.dylib') then
    begin
      BaseSSLName := d + 'libssl';
      BaseCryptoName := d + 'libcrypto';
      LibreSSLSupport := lssDisabled;
      Exit;
    end;
end;
{$elseif defined(UNIX)}
var i: Integer;
begin
  for i := Low(DLLVersions) to High(DLLVersions) do
    if DLLVersions[i] = '.3' then Exit;
  // Shift right from slot 2, dropping the last (oldest, 0.9.x) entry.
  for i := High(DLLVersions) downto Low(DLLVersions) + 2 do
    DLLVersions[i] := DLLVersions[i - 1];
  DLLVersions[Low(DLLVersions) + 1] := '.3';
end;
{$else}
begin
end;
{$endif}

initialization
  InitCriticalSection(ApiLock);
  // Before anything can call InitSSLInterface (the first TLS connection does).
  EnsureOpenSsl3Names;
  // opensslsockets' own initialization (which installs TOpenSSLSocketHandler) has
  // already run, since this unit uses it: replace it with the verifying handler.
  TSSLSocketHandler.SetDefaultHandlerClass(TTlsVerifyHandler);
  LoadEnvAnchors;

// No finalization: background fetch threads may still be connecting while the
// process shuts down, so the lock and the anchor list stay valid until exit.
end.
