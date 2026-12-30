unit uaitalk;

{ The conversation as the person reads it: who said what. And its record on disk, one for
  each program, in the folder of the preferences and never beside the program. Adapted from
  OctaFlex, of the same author. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpjson;

type
  { The editor says what was done: a step, an error, a file accepted. }
  TSpeaker = (spEditor, spPerson, spAssistant);

  TSpoken = record
    Who: TSpeaker;
    Words: String;             // with #10
    { What went with the words, by name. }
    Files: String;
  end;

  TTalk = class
  private
    FAll: array of TSpoken;
    FLength: Integer;
    function GetSpoken(AIndex: Integer): TSpoken;
  public
    procedure Add(AWho: TSpeaker; const AWords: String; const AFiles: String = '');
    { In the place of the last one: a step gives way to the next. }
    procedure Change(const AWords: String);
    { AFrom and what came after it, when the request goes back to the box. }
    procedure Drop(AFrom: Integer);
    procedure Clear;
    function Count: Integer;
    { For who copies all of it. }
    function Plain: String;
    function AsJson: TJSONArray;
    { What is not as AsJson writes it is left out. }
    procedure FromJson(AAll: TJSONArray);
    property Spoken[AIndex: Integer]: TSpoken read GetSpoken; default;
  end;

resourcestring
  SYou = 'You';
  SAssistant = 'Assistant';

{ The record of AProgram, a whole path, in AFolder. AWhat stays of who calls. False: it
  could not be written, and the conversation goes on in the memory. }
function KeepTalk(const AFolder, AProgram: String; AWhat: TJSONObject): Boolean;
{ Nil when there is none, or it cannot be read. }
function KeptTalk(const AFolder, AProgram: String): TJSONObject;
procedure ForgetTalk(const AFolder, AProgram: String);

implementation

uses
  jsonparser, md5, LazUTF8, LazFileUtils;

const
  Most = 200000;               // bytes; the oldest ones go
  Names: array[TSpeaker] of String = ('editor', 'person', 'assistant');

procedure TTalk.Add(AWho: TSpeaker; const AWords, AFiles: String);
var
  S: TSpoken;
begin
  S.Who := AWho;
  S.Files := AFiles;
  S.Words := StringReplace(StringReplace(AWords, #13#10, #10, [rfReplaceAll]), #13, #10, [rfReplaceAll]);
  Insert(S, FAll, Length(FAll));
  Inc(FLength, Length(S.Words));
  while (FLength > Most) and (Length(FAll) > 1) do
  begin
    Dec(FLength, Length(FAll[0].Words));
    Delete(FAll, 0, 1);
  end;
end;

procedure TTalk.Change(const AWords: String);
var
  S: TSpoken;
begin
  if FAll = nil then
    Exit;
  S := FAll[High(FAll)];
  Drop(High(FAll));
  Add(S.Who, AWords, S.Files);
end;

procedure TTalk.Drop(AFrom: Integer);
begin
  if AFrom < 0 then
    AFrom := 0;
  while Length(FAll) > AFrom do
  begin
    Dec(FLength, Length(FAll[High(FAll)].Words));
    SetLength(FAll, High(FAll));
  end;
end;

procedure TTalk.Clear;
begin
  FAll := nil;
  FLength := 0;
end;

function TTalk.Count: Integer;
begin
  Result := Length(FAll);
end;

function TTalk.GetSpoken(AIndex: Integer): TSpoken;
begin
  Result := FAll[AIndex];
end;

function TTalk.Plain: String;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(FAll) do
  begin
    if Result <> '' then
      Result := Result + #10#10;
    case FAll[I].Who of
      spPerson: Result := Result + SYou + ':'#10;
      spAssistant: Result := Result + SAssistant + ':'#10;
      spEditor: ;
    end;
    Result := Result + FAll[I].Words;
    if FAll[I].Files <> '' then
      Result := Result + #10'[' + FAll[I].Files + ']';
  end;
  Result := AdjustLineBreaks(Result);
end;

function TTalk.AsJson: TJSONArray;
var
  I: Integer;
  O: TJSONObject;
begin
  Result := TJSONArray.Create;
  for I := 0 to High(FAll) do
  begin
    O := TJSONObject.Create(['who', Names[FAll[I].Who], 'words', FAll[I].Words]);
    if FAll[I].Files <> '' then
      O.Add('files', FAll[I].Files);
    Result.Add(O);
  end;
end;

procedure TTalk.FromJson(AAll: TJSONArray);
var
  I: Integer;
  K: TSpeaker;
  O: TJSONObject;
  Files: String;
begin
  Clear;
  for I := 0 to AAll.Count - 1 do
  begin
    if not (AAll.Items[I] is TJSONObject) then
      Continue;
    O := TJSONObject(AAll.Items[I]);
    if (O.Find('words', jtString) = nil) or (O.Find('who', jtString) = nil) then
      Continue;
    Files := '';
    if O.Find('files', jtString) <> nil then
      Files := O.Strings['files'];
    for K := Low(TSpeaker) to High(TSpeaker) do
      if O.Strings['who'] = Names[K] then
        Add(K, O.Strings['words'], Files);
  end;
end;

{ ---- the records ---- }

function RecordOf(const AFolder, AProgram: String): String;
var
  Name: String;
begin
  Name := AProgram;
  {$IFDEF WINDOWS}
  Name := UTF8LowerCase(StringReplace(Name, '/', '\', [rfReplaceAll]));
  {$ENDIF}
  Result := AppendPathDelim(AFolder) + MD5Print(MD5String(Name)) + '.json';
end;

function KeepTalk(const AFolder, AProgram: String; AWhat: TJSONObject): Boolean;
var
  Name: String;
  Bytes: String;
  F: TFileStream;
begin
  Result := False;
  AWhat.Strings['program'] := AProgram;
  Name := RecordOf(AFolder, AProgram);
  Bytes := AWhat.AsJSON;
  try
    if not ForceDirectoriesUTF8(AFolder) then
      Exit;
    { Beside it first, so that a full disk does not cost the one that is there. }
    F := TFileStream.Create(Name + '.new', fmCreate);
    try
      F.WriteBuffer(Bytes[1], Length(Bytes));
    finally
      F.Free;
    end;
    if FileExistsUTF8(Name) and not DeleteFileUTF8(Name) then
      Exit;
    Result := RenameFileUTF8(Name + '.new', Name);
  except
    on EStreamError do ;
    on EInOutError do ;
  end;
end;

function KeptTalk(const AFolder, AProgram: String): TJSONObject;
var
  Name: String;
  F: TFileStream;
  D: TJSONData;
begin
  Result := nil;
  Name := RecordOf(AFolder, AProgram);
  if not FileExistsUTF8(Name) then
    Exit;
  D := nil;
  try
    F := TFileStream.Create(Name, fmOpenRead or fmShareDenyWrite);
    try
      D := GetJSON(F);
    finally
      F.Free;
    end;
  except
    { Cut in the middle, or not ours. }
    on E: Exception do
      D := nil;
  end;
  if D is TJSONObject then
    Result := TJSONObject(D)
  else
    D.Free;
end;

procedure ForgetTalk(const AFolder, AProgram: String);
begin
  DeleteFileUTF8(RecordOf(AFolder, AProgram));
end;

end.
