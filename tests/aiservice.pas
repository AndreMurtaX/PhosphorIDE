{ A SERVICE THAT ANSWERS WHAT A TEST TELLS IT TO: a socket on 127.0.0.1 that keeps what
  it was sent. The assistant is tested against this one and never against a real one,
  so the tests need no key, no network and no money. }
unit aiservice;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs;

type
  TReply = record
    Status: Integer;
    Headers: String;           // each with its #13#10
    Body: String;
    Wait: Integer;             // ms between the first half of the body and the second
  end;
  TReplies = array of TReply;

  TFakeService = class(TThread)
  private
    FSocket: PtrInt;
    FPort: Integer;
    FReplies: TReplies;
    FRequests: array of String;
    FLock: TCriticalSection;
    procedure Serve(ASocket: PtrInt);
  protected
    procedure Execute; override;
  public
    { After the last of the replies, the last one again. }
    constructor Create(const AReplies: array of TReply; APort: Integer = 0);
    destructor Destroy; override;
    function Origin: String;
    { Whole, with the headers. '' when there were not so many. }
    function Request(AIndex: Integer): String;
    function Count: Integer;
    property Port: Integer read FPort;
  end;

function Reply(AStatus: Integer; const ABody: String; const AHeaders: String = '';
  AWait: Integer = 0): TReply;
{ An answer in events: blocks from Say and Use, and why it ended. }
function Answer(const ABlocks: array of String; const AReason: String = 'end_turn';
  AWait: Integer = 0): TReply;
function Say(const AWords: String): String;
{ AInput: JSON. }
function Use(const AId, AName, AInput: String): String;

implementation

uses
  Sockets, fpjson;

function Quoted(const S: String): String;
begin
  Result := '"' + StringToJSONString(S) + '"';
end;

function Reply(AStatus: Integer; const ABody, AHeaders: String; AWait: Integer): TReply;
begin
  Result.Status := AStatus;
  Result.Body := ABody;
  Result.Headers := AHeaders;
  Result.Wait := AWait;
end;

function Say(const AWords: String): String;
begin
  Result := '{"type":"text","text":""}|{"type":"text_delta","text":' + Quoted(AWords) + '}';
end;

function Use(const AId, AName, AInput: String): String;
begin
  Result := '{"type":"tool_use","id":' + Quoted(AId) + ',"name":' + Quoted(AName) +
    ',"input":{}}|{"type":"input_json_delta","partial_json":' + Quoted(AInput) + '}';
end;

function Answer(const ABlocks: array of String; const AReason: String;
  AWait: Integer): TReply;
var
  S: String;
  I, P: Integer;

  procedure Event(const AData: String);
  begin
    S := S + 'data: ' + AData + #10#10;
  end;

begin
  S := '';
  Event('{"type":"message_start","message":{"usage":{"input_tokens":1000,"output_tokens":1}}}');
  for I := 0 to High(ABlocks) do
  begin
    P := Pos('}|{', ABlocks[I]);
    Event(Format('{"type":"content_block_start","index":%d,"content_block":%s}',
      [I, Copy(ABlocks[I], 1, P)]));
    Event(Format('{"type":"content_block_delta","index":%d,"delta":%s}',
      [I, Copy(ABlocks[I], P + 2, MaxInt)]));
    Event(Format('{"type":"content_block_stop","index":%d}', [I]));
  end;
  Event('{"type":"message_delta","delta":{"stop_reason":' + Quoted(AReason) +
    '},"usage":{"output_tokens":100}}');
  Event('{"type":"message_stop"}');
  Result := Reply(200, S, 'Content-Type: text/event-stream'#13#10, AWait);
end;

constructor TFakeService.Create(const AReplies: array of TReply; APort: Integer);
var
  A: TInetSockAddr;
  Size: TSockLen;
  I: Integer;
begin
  FLock := TCriticalSection.Create;
  SetLength(FReplies, Length(AReplies));
  for I := 0 to High(AReplies) do
    FReplies[I] := AReplies[I];
  FSocket := fpSocket(AF_INET, SOCK_STREAM, 0);
  A := Default(TInetSockAddr);
  A.sin_family := AF_INET;
  A.sin_port := htons(APort);
  A.sin_addr := StrToNetAddr('127.0.0.1');
  if (fpBind(FSocket, @A, SizeOf(A)) <> 0) or (fpListen(FSocket, 8) <> 0) then
    raise Exception.Create('the service of the tests could not listen');
  Size := SizeOf(A);
  fpGetSockName(FSocket, @A, @Size);
  FPort := ntohs(A.sin_port);
  inherited Create(False);
end;

destructor TFakeService.Destroy;
var
  A: TInetSockAddr;
  S: PtrInt;
begin
  Terminate;
  { Wakes the accept that waits. }
  S := fpSocket(AF_INET, SOCK_STREAM, 0);
  A := Default(TInetSockAddr);
  A.sin_family := AF_INET;
  A.sin_port := htons(FPort);
  A.sin_addr := StrToNetAddr('127.0.0.1');
  fpConnect(S, @A, SizeOf(A));
  CloseSocket(S);
  WaitFor;
  CloseSocket(FSocket);
  FLock.Free;
  inherited Destroy;
end;

function TFakeService.Origin: String;
begin
  Result := 'http://127.0.0.1:' + IntToStr(FPort);
end;

function TFakeService.Request(AIndex: Integer): String;
begin
  Result := '';
  FLock.Enter;
  if AIndex < Length(FRequests) then
    Result := FRequests[AIndex];
  FLock.Leave;
end;

function TFakeService.Count: Integer;
begin
  FLock.Enter;
  Result := Length(FRequests);
  FLock.Leave;
end;

procedure TFakeService.Execute;
var
  S: PtrInt;
begin
  while not Terminated do
  begin
    S := fpAccept(FSocket, nil, nil);
    if S < 0 then
      Continue;
    if not Terminated then
      Serve(S);
    fpShutdown(S, 2);
    CloseSocket(S);
  end;
end;

procedure TFakeService.Serve(ASocket: PtrInt);
var
  Buf: array[0..8191] of AnsiChar;
  All, Part, Head: String;
  N, P, Size: Integer;
  R: TReply;

  procedure Send(const S: String);
  var
    At, Sent: Integer;
  begin
    At := 1;
    while At <= Length(S) do
    begin
      Sent := fpSend(ASocket, @S[At], Length(S) - At + 1, {$IFDEF LINUX}$4000{$ELSE}0{$ENDIF});
      if Sent <= 0 then
        Exit;
      Inc(At, Sent);
    end;
  end;

begin
  All := '';
  Size := MaxInt;
  repeat
    N := fpRecv(ASocket, @Buf[0], SizeOf(Buf), 0);
    if N <= 0 then
      Break;
    SetString(Part, PAnsiChar(@Buf[0]), N);
    All := All + Part;
    P := Pos(#13#10#13#10, All);
    if (P > 0) and (Size = MaxInt) then
    begin
      Head := LowerCase(Copy(All, 1, P + 1));
      Size := P + 3;
      N := Pos(#10'content-length:', Head);
      if N > 0 then
      begin
        Delete(Head, 1, N + 15);
        Inc(Size, StrToIntDef(Trim(Copy(Head, 1, Pos(#13, Head) - 1)), 0));
      end;
    end;
  until Length(All) >= Size;

  FLock.Enter;
  N := Length(FRequests);
  Insert(All, FRequests, N);
  FLock.Leave;
  if N > High(FReplies) then
    N := High(FReplies);
  R := FReplies[N];
  Send(Format('HTTP/1.1 %d Test'#13#10'Connection: close'#13#10'%s'#13#10,
    [R.Status, R.Headers]));
  if R.Wait = 0 then
    Send(R.Body)
  else
  begin
    N := Length(R.Body) div 2;
    Send(Copy(R.Body, 1, N));
    while (R.Wait > 0) and not Terminated do
    begin
      Sleep(20);
      Dec(R.Wait, 20);
    end;
    Send(Copy(R.Body, N + 1, MaxInt));
  end;
end;

end.
