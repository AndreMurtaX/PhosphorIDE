unit uaiattach;

{ WHAT THE PERSON SENDS WITH A REQUEST: pictures, PDFs and texts. What a file is comes from
  its first bytes, and not from its name. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, uaiservices;

const
  MostPicture = 5 * 1024 * 1024;
  MostText = 512 * 1024;
  { Of all that goes with one request. The service takes 32 MB, and base64 makes three
    bytes four. }
  MostAttached = 22 * 1024 * 1024;

type
  { The words are for the person. }
  EAiAttach = class(Exception);

  TAttachKind = (akPicture, akDocument, akText);

  TAttachment = record
    Name: String;
    Kind: TAttachKind;
    Media: String;
    Data: String;              // the bytes; of a text, in UTF-8
  end;
  TAttachments = array of TAttachment;

function AttachmentOf(const AName, ABytes: String): TAttachment;
function ReadAttachment(const APath: String): TAttachment;
{ Is no side of a PNG longer? True of what is no PNG. }
function PngFits(const ABytes: String; AMost: Integer): Boolean;
{ '' when all of it may go to this model, or why not. }
function AttachDefect(const AAll: TAttachments; const AModel: TModelInfo): String;
{ The blocks of a message, of who calls. Nil when there is none. }
function BlocksOf(const AAll: TAttachments): TJSONArray;
{ The names, for the conversation. }
function NamesOf(const AAll: TAttachments): String;

implementation

uses
  Classes, base64, LazUTF8, LConvEncoding, LazFileUtils, utextfile;

resourcestring
  SEmpty = '%s is empty.';
  SNoFile = '%s could not be read: %s';
  SBigPicture = '%s has more than 5 MB. Save the picture smaller.';
  SBigText = '%s has more than 512 KB of text. Send only the part that matters.';
  SBigAll = 'What goes with one request may have 22 MB. Take something out.';
  SUnknown = '%s is not a picture (PNG, JPEG, GIF or WebP), a PDF or a text.';
  SNoPictures = '%s does not take pictures. Choose another model, or take the picture out.';
  SNoDocuments = '%s does not take PDFs. Choose a model of Anthropic, OpenAI or Google, or take the PDF out.';

function Starts(const ABytes, AWith: String): Boolean;
begin
  Result := Copy(ABytes, 1, Length(AWith)) = AWith;
end;

function PictureType(const ABytes: String): String;
begin
  Result := '';
  if Starts(ABytes, #$89'PNG'#13#10#$1A#10) then
    Result := 'image/png'
  else if Starts(ABytes, #$FF#$D8#$FF) then
    Result := 'image/jpeg'
  else if Starts(ABytes, 'GIF87a') or Starts(ABytes, 'GIF89a') then
    Result := 'image/gif'
  else if Starts(ABytes, 'RIFF') and (Copy(ABytes, 9, 4) = 'WEBP') then
    Result := 'image/webp';
end;

function PngFits(const ABytes: String; AMost: Integer): Boolean;

  function Side(AAt: Integer): Int64;
  var
    I: Integer;
  begin
    Result := 0;
    for I := AAt to AAt + 3 do
      Result := Result * 256 + Ord(ABytes[I]);
  end;

begin
  Result := (Length(ABytes) < 24) or (PictureType(ABytes) <> 'image/png') or
    ((Side(17) <= AMost) and (Side(21) <= AMost));
end;

function AttachmentOf(const AName, ABytes: String): TAttachment;
var
  S: String;
begin
  Result := Default(TAttachment);
  Result.Name := AName;
  Result.Data := ABytes;
  if ABytes = '' then
    raise EAiAttach.CreateFmt(SEmpty, [AName]);
  Result.Media := PictureType(ABytes);
  if Result.Media <> '' then
  begin
    Result.Kind := akPicture;
    if Length(ABytes) > MostPicture then
      raise EAiAttach.CreateFmt(SBigPicture, [AName]);
    Exit;
  end;
  if Starts(ABytes, '%PDF-') then
  begin
    Result.Kind := akDocument;
    Result.Media := 'application/pdf';
    if Length(ABytes) > MostAttached then
      raise EAiAttach.Create(SBigAll);
    Exit;
  end;
  Result.Kind := akText;
  Result.Media := 'text/plain';
  if Length(ABytes) > MostText then
    raise EAiAttach.CreateFmt(SBigText, [AName]);
  S := ABytes;
  if Starts(S, #$FF#$FE) then
    S := UCS2LEToUTF8(Copy(S, 3, MaxInt))
  else if Starts(S, #$FE#$FF) then
    S := UCS2BEToUTF8(Copy(S, 3, MaxInt))
  else if Starts(S, #$EF#$BB#$BF) then
    Delete(S, 1, 3);
  if Pos(#0, S) > 0 then
    raise EAiAttach.CreateFmt(SUnknown, [AName]);
  { A spreadsheet of an older Windows program writes this. }
  if FindInvalidUTF8Codepoint(PChar(S), Length(S)) >= 0 then
    S := CP1252ToUTF8(S);
  Result.Data := S;
end;

function ReadAttachment(const APath: String): TAttachment;
var
  Name, Bytes: String;
begin
  Name := ExtractFileName(APath);
  if FileSizeUtf8(APath) > MostAttached then
    raise EAiAttach.Create(SBigAll);
  try
    Bytes := ReadWholeFile(APath);
  except
    on E: Exception do
      raise EAiAttach.CreateFmt(SNoFile, [Name, E.Message]);
  end;
  Result := AttachmentOf(Name, Bytes);
end;

function AttachDefect(const AAll: TAttachments; const AModel: TModelInfo): String;
var
  A: TAttachment;
  All: Int64;
begin
  All := 0;
  for A in AAll do
  begin
    Inc(All, Length(A.Data));
    if (A.Kind = akPicture) and not AModel.Sees then
      Exit(Format(SNoPictures, [AModel.Name]));
    if (A.Kind = akDocument) and not (AModel.Service in [skAnthropic, skOpenAI, skGoogle]) then
      Exit(Format(SNoDocuments, [AModel.Name]));
  end;
  Result := '';
  if All > MostAttached then
    Result := SBigAll;
end;

{ For between the quotes of a tag. }
function Tame(const AName: String): String;
var
  I: Integer;
begin
  Result := AName;
  for I := 1 to Length(Result) do
    if Result[I] in [#0..#31, '"', '<', '>', '&'] then
      Result[I] := '_';
end;

function BlocksOf(const AAll: TAttachments): TJSONArray;
const
  Types: array[TAttachKind] of String = ('image', 'document', 'text');
var
  A: TAttachment;
begin
  Result := nil;
  for A in AAll do
  begin
    if Result = nil then
      Result := TJSONArray.Create;
    if A.Kind = akText then
      Result.Add(TJSONObject.Create(['type', 'text', 'text', '<attached name="' +
        Tame(A.Name) + '">'#10 + StringReplace(A.Data, #13#10, #10, [rfReplaceAll]) +
        #10'</attached>']))
    else
      Result.Add(TJSONObject.Create(['type', Types[A.Kind], 'source',
        TJSONObject.Create(['type', 'base64', 'media_type', A.Media,
          'data', EncodeStringBase64(A.Data)])]));
  end;
end;

function NamesOf(const AAll: TAttachments): String;
var
  A: TAttachment;
begin
  Result := '';
  for A in AAll do
  begin
    if Result <> '' then
      Result := Result + ', ';
    Result := Result + A.Name;
  end;
end;

end.
