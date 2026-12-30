unit uaiservices;

{ FROM THE ASSISTANT OF OCTAFLEX STUDIO, by the same author.

  Who answers the assistant: Anthropic, OpenRouter, which gives the models of many companies with one key,
  DeepSeek, or Ollama, with models in this computer. All take requests in the format of Anthropic. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson;

type
  TServiceKind = (skAnthropic, skOpenRouter, skDeepSeek, skOllama);

  TService = record
    Name, Origin, Path: string;
    KeyStart: string;           // '': it takes no key
    Billing: string;            // where the person adds credit
  end;

  TModelInfo = record
    Service: TServiceKind;
    Id, Name: string;
    Input, Output: Double;      // US$ per million of tokens; below zero, not known
    Sees: Boolean;              // it takes pictures
    First: Boolean;             // the newest of a company that is good for this work
    MostOut: Integer;           // tokens of one answer; 0: not known
  end;
  TModels = array of TModelInfo;

const
  SERVICES: array[TServiceKind] of TService = (
    (Name: 'Anthropic'; Origin: 'https://api.anthropic.com'; Path: '/v1/messages'; KeyStart: 'sk-ant-'; Billing: 'platform.claude.com, in Billing'),
    (Name: 'OpenRouter'; Origin: 'https://openrouter.ai'; Path: '/api/v1/messages'; KeyStart: 'sk-or-'; Billing: 'openrouter.ai'),
    (Name: 'DeepSeek'; Origin: 'https://api.deepseek.com'; Path: '/anthropic/v1/messages'; KeyStart: 'sk-'; Billing: 'platform.deepseek.com, in Top up'),
    (Name: 'Ollama'; Origin: 'http://127.0.0.1:11434'; Path: '/v1/messages'; KeyStart: ''; Billing: ''));

{ The models of OpenRouter that call tools: first the newest of each company in COMPANIES, then the others by name. }
function OpenRouterModels(const Json: string): TModels;
{ The ones of DeepSeek itself. Its list needs a key and has no prices, so they are here. }
function DeepSeekModels: TModels;
{ US$. Its service does not tell it. UTC: when it answered. -1: the price is not known. }
function DeepSeekCost(const Id: string; Fresh, Cached, Output: Int64; const UTC: TDateTime): Double;
{ The names in the answer of /api/tags. }
function OllamaNames(const Json: string): TStringArray;
{ From the answer of /api/show. False: it does not call tools, and cannot work here. }
function OllamaModel(const Name, Json: string; out M: TModelInfo): Boolean;
{ For the preferences, and back. }
function WordsOf(const M: TModelInfo): string;
function ModelFrom(const Words: string; out M: TModelInfo): Boolean;

implementation

uses
  Math, DateUtils, jsonparser;

const
  COMPANIES: array[0..3] of string = ('anthropic', 'openai', 'google', 'deepseek');
  MOST_ID = 200;
  { Read in api-docs.deepseek.com/quick_start/pricing on 2026-12-29. In the busy hours, twice as much. }
  DEEPSEEK: array[0..1] of record Id, Name: string; Input, Output, Cached: Double; Sees: Boolean end = (
    (Id: 'deepseek-flash'; Name: 'DeepSeek Flash'; Input: 0.15; Output: 0.6; Cached: 0.003; Sees: True),
    (Id: 'deepseek-v4-pro'; Name: 'DeepSeek V4 Pro'; Input: 0.66; Output: 1.98; Cached: 0.022; Sees: False));
function Parsed(const S: string): TJSONObject;
var
  D: TJSONData;
begin
  D := nil;
  try
    D := GetJSON(S);
  except
    on Exception do
      D := nil;
  end;
  if D is TJSONObject then
    Exit(TJSONObject(D));
  D.Free;
  Result := nil;
end;

function Words(O: TJSONObject; const Name: string): string;
var
  D: TJSONData;
begin
  Result := '';
  D := nil;
  if O <> nil then
    D := O.Find(Name);
  if D is TJSONString then
    Result := D.AsString;
end;

function Member(O: TJSONObject; const Name: string): TJSONObject;
var
  D: TJSONData;
begin
  D := nil;
  if O <> nil then
    D := O.Find(Name);
  if D is TJSONObject then
    Result := TJSONObject(D)
  else
    Result := nil;
end;

function Items(O: TJSONObject; const Name: string): TJSONArray;
var
  D: TJSONData;
begin
  D := nil;
  if O <> nil then
    D := O.Find(Name);
  if D is TJSONArray then
    Result := TJSONArray(D)
  else
    Result := nil;
end;

function Has(A: TJSONArray; const Value: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  if A <> nil then
    for I := 0 to A.Count - 1 do
      if (A[I] is TJSONString) and (A[I].AsString = Value) then
        Exit(True);
end;

function GoodId(const S: string): Boolean;
var
  C: Char;
begin
  Result := (S <> '') and (Length(S) <= MOST_ID);
  for C in S do
    Result := Result and (C > ' ');
end;

{ US$ of one token, as a text, to US$ of a million. }
function PriceOf(O: TJSONObject; const Name: string): Double;
var
  F: TFormatSettings;
begin
  F := DefaultFormatSettings;
  F.DecimalSeparator := '.';
  F.ThousandSeparator := #0;
  Result := StrToFloatDef(Words(O, Name), -1, F);
  if Result >= 0 then
    Result := Result * 1000000
  else
    Result := -1;
end;

{ Its place among the companies that come first; -1 for the others. '~' marks the name that is always the newest one. }
function PlaceOf(const M: TModelInfo): Integer;
begin
  for Result := 0 to High(COMPANIES) do
    if Pos('~' + COMPANIES[Result] + '/', M.Id) = 1 then
      Exit;
  Result := -1;
end;

function Before(const A, B: TModelInfo): Boolean;
begin
  if A.First <> B.First then
    Exit(A.First);
  if A.First then
  begin
    if PlaceOf(A) <> PlaceOf(B) then
      Exit(PlaceOf(A) < PlaceOf(B));
    if A.Output <> B.Output then
      Exit(A.Output > B.Output);
  end;
  Result := CompareText(A.Name, B.Name) < 0;
end;

procedure Sort(var L: TModels);
var
  I, K: Integer;
  M: TModelInfo;
begin
  for I := 1 to High(L) do
  begin
    M := L[I];
    K := I - 1;
    while (K >= 0) and Before(M, L[K]) do
    begin
      L[K + 1] := L[K];
      Dec(K);
    end;
    L[K + 1] := M;
  end;
end;

function OpenRouterModels(const Json: string): TModels;
var
  O, E: TJSONObject;
  Data: TJSONArray;
  D: TJSONData;
  M: TModelInfo;
  I: Integer;
begin
  Result := nil;
  O := Parsed(Json);
  try
    Data := Items(O, 'data');
    if Data = nil then
      Exit;
    for I := 0 to Data.Count - 1 do
    begin
      if not (Data[I] is TJSONObject) then
        Continue;
      E := TJSONObject(Data[I]);
      M := Default(TModelInfo);
      M.Service := skOpenRouter;
      M.Id := Words(E, 'id');
      if not GoodId(M.Id) or not Has(Items(E, 'supported_parameters'), 'tools') or
        not Has(Items(E, 'endpoints'), '/api/v1/messages') then
        Continue;
      M.Name := Words(E, 'name');
      if M.Name = '' then
        M.Name := M.Id;
      M.Input := PriceOf(Member(E, 'pricing'), 'prompt');
      M.Output := PriceOf(Member(E, 'pricing'), 'completion');
      M.Sees := Has(Items(Member(E, 'architecture'), 'input_modalities'), 'image');
      D := nil;
      if Member(E, 'top_provider') <> nil then
        D := Member(E, 'top_provider').Find('max_completion_tokens');
      if (D <> nil) and (D.JSONType = jtNumber) then
        M.MostOut := Trunc(EnsureRange(D.AsFloat, 0, MaxInt));
      M.First := (PlaceOf(M) >= 0) and (Pos(':', M.Id) = 0);
      Insert(M, Result, Length(Result));
    end;
  finally
    O.Free;
  end;
  Sort(Result);
end;

function DeepSeekModels: TModels;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(DEEPSEEK));
  for I := 0 to High(DEEPSEEK) do
  begin
    Result[I] := Default(TModelInfo);
    Result[I].Service := skDeepSeek;
    Result[I].Id := DEEPSEEK[I].Id;
    Result[I].Name := DEEPSEEK[I].Name;
    Result[I].Input := DEEPSEEK[I].Input;
    Result[I].Output := DEEPSEEK[I].Output;
    Result[I].Sees := DEEPSEEK[I].Sees;
  end;
end;

{ From Monday to Friday. The holidays of China are not known here: on them, the cost shown is more than the true one. }
function Busy(const UTC: TDateTime): Boolean;
begin
  Result := (DayOfTheWeek(UTC) <= DayFriday) and (HourOf(UTC) in [1..3, 6..9]);
end;

function DeepSeekCost(const Id: string; Fresh, Cached, Output: Int64; const UTC: TDateTime): Double;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(DEEPSEEK) do
    if DEEPSEEK[I].Id = Id then
    begin
      Result := (Fresh * DEEPSEEK[I].Input + Cached * DEEPSEEK[I].Cached + Output * DEEPSEEK[I].Output) / 1000000;
      if Busy(UTC) then
        Result := 2 * Result;
    end;
end;

function OllamaNames(const Json: string): TStringArray;
var
  O: TJSONObject;
  L: TJSONArray;
  I: Integer;
  S: string;
begin
  Result := nil;
  O := Parsed(Json);
  try
    L := Items(O, 'models');
    if L <> nil then
      for I := 0 to L.Count - 1 do
        if L[I] is TJSONObject then
        begin
          S := Words(TJSONObject(L[I]), 'name');
          if GoodId(S) then
            Insert(S, Result, Length(Result));
        end;
  finally
    O.Free;
  end;
end;

function IsRemote(const Name: string): Boolean;
begin
  Result := (Pos(':cloud', LowerCase(Name)) > 0) or
    ((Length(Name) > 6) and (LowerCase(Copy(Name, Length(Name) - 5, 6)) = '-cloud'));
end;

function OllamaModel(const Name, Json: string; out M: TModelInfo): Boolean;
var
  O: TJSONObject;
begin
  M := Default(TModelInfo);
  M.Service := skOllama;
  M.Id := Name;
  M.Name := Name;
  O := Parsed(Json);
  try
    { Ollama also lists models that run in its own servers. The assistant says that nothing
      leaves this computer, so those are not for it. }
    Result := Has(Items(O, 'capabilities'), 'tools') and not IsRemote(Name) and
      (Words(O, 'remote_host') = '') and (Words(O, 'remote_model') = '');
    M.Sees := Has(Items(O, 'capabilities'), 'vision');
  finally
    O.Free;
  end;
end;

function WordsOf(const M: TModelInfo): string;
var
  O: TJSONObject;
begin
  O := TJSONObject.Create(['service', SERVICES[M.Service].Name, 'id', M.Id, 'name', M.Name, 'input', M.Input, 'output', M.Output,
    'sees', M.Sees, 'most', M.MostOut]);
  try
    Result := O.AsJSON;
  finally
    O.Free;
  end;
end;

function ModelFrom(const Words: string; out M: TModelInfo): Boolean;
var
  O: TJSONObject;
  K: TServiceKind;
  Service: string;
begin
  Result := False;
  M := Default(TModelInfo);
  O := Parsed(Words);
  if O = nil then
    Exit;
  try
    try
      Service := O.Get('service', '');
      for K in TServiceKind do
        if SERVICES[K].Name = Service then
        begin
          M.Service := K;
          Result := True;
        end;
      M.Id := O.Get('id', '');
      M.Name := O.Get('name', M.Id);
      M.Input := O.Get('input', Double(-1));
      M.Output := O.Get('output', Double(-1));
      M.Sees := O.Get('sees', False);
      M.MostOut := Max(0, O.Get('most', 0));
      Result := Result and GoodId(M.Id) and
        ((M.Service <> skOllama) or not IsRemote(M.Id));
    except
      { The person may have changed the file by hand. }
      on Exception do
        Result := False;
    end;
  finally
    O.Free;
  end;
end;

end.
