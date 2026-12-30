unit uaidiff;

{ WHAT CHANGED BETWEEN TWO TEXTS, in lines. The person reads it before accepting, and the
  editor changes only those lines, so that breakpoints and the caret stay where they were. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  { OldCount lines from OldFirst give way to NewCount lines from NewFirst. From zero. }
  TDiffPart = record
    OldFirst, OldCount, NewFirst, NewCount: Integer;
  end;
  TDiffParts = array of TDiffPart;

  TDiffKind = (dkSame, dkRemoved, dkAdded, dkGap);
  TDiffLine = record
    Kind: TDiffKind;
    Text: String;
    { From one; 0 where it has none. }
    OldNo, NewNo: Integer;
  end;
  TDiffLines = array of TDiffLine;

{ The lines of a text. An empty one has one line, and a last break begins no other. }
function LinesOf(const AText: String): TStringArray;
{ From the first to the last. }
function DiffOf(const AOld, ANew: TStringArray): TDiffParts;
{ For who reads: the changes, with AAround lines of what is around each. }
function DiffLines(const AOld, ANew: String; AAround: Integer = 3): TDiffLines;
procedure CountChanges(const AOld, ANew: String; out AAdded, ARemoved: Integer);

implementation

const
  { Texts that differ in more than this are not compared line by line: the memory it takes
    grows with the square of it. }
  MostSteps = 1200;

function LinesOf(const AText: String): TStringArray;
var
  I, N, From: Integer;
begin
  Result := nil;
  N := 1;
  for I := 1 to Length(AText) - 1 do
    if AText[I] = #10 then
      Inc(N);
  SetLength(Result, N);
  N := 0;
  From := 1;
  for I := 1 to Length(AText) do
    if AText[I] = #10 then
    begin
      Result[N] := Copy(AText, From, I - From);
      Inc(N);
      From := I + 1;
    end;
  if N < Length(Result) then
    Result[N] := Copy(AText, From, MaxInt);
end;

{ Myers, "An O(ND) Difference Algorithm and Its Variations", 1986. }
function DiffOf(const AOld, ANew: TStringArray): TDiffParts;
var
  Head, OldN, NewN, Depth, K, X, Y, Most, Count: Integer;
  V: array of Integer;
  Steps: array of array of Integer;
  Gone, Come: array of Boolean;

  procedure Add(AOldFirst, AOldCount, ANewFirst, ANewCount: Integer);
  begin
    SetLength(DiffOf, Count + 1);
    DiffOf[Count].OldFirst := AOldFirst;
    DiffOf[Count].OldCount := AOldCount;
    DiffOf[Count].NewFirst := ANewFirst;
    DiffOf[Count].NewCount := ANewCount;
    Inc(Count);
  end;

  { Is the best way to diagonal K, in step ADepth, by a line that came? }
  function Down(const AFrom: array of Integer; ADepth, AK: Integer): Boolean;
  begin
    Result := (AK = -ADepth) or
      ((AK <> ADepth) and (AFrom[Most + AK - 1] < AFrom[Most + AK + 1]));
  end;

  { The step that got to the end of both, or -1. }
  function Meet: Integer;
  var
    D: Integer;
  begin
    for D := 0 to Most do
    begin
      Steps[D] := Copy(V);
      K := -D;
      while K <= D do
      begin
        if Down(V, D, K) then
          X := V[Most + K + 1]
        else
          X := V[Most + K - 1] + 1;
        Y := X - K;
        while (X < OldN) and (Y < NewN) and (AOld[Head + X] = ANew[Head + Y]) do
        begin
          Inc(X);
          Inc(Y);
        end;
        V[Most + K] := X;
        if (X >= OldN) and (Y >= NewN) then
          Exit(D);
        Inc(K, 2);
      end;
    end;
    Result := -1;
  end;

var
  I, J: Integer;
begin
  Result := nil;
  Count := 0;
  Head := 0;
  while (Head < Length(AOld)) and (Head < Length(ANew)) and (AOld[Head] = ANew[Head]) do
    Inc(Head);
  OldN := Length(AOld) - Head;
  NewN := Length(ANew) - Head;
  while (OldN > 0) and (NewN > 0) and (AOld[Head + OldN - 1] = ANew[Head + NewN - 1]) do
  begin
    Dec(OldN);
    Dec(NewN);
  end;
  if OldN + NewN = 0 then
    Exit;
  Most := OldN + NewN;
  if Most > MostSteps then
    Most := MostSteps;
  V := nil;
  SetLength(V, 2 * Most + 3);
  Steps := nil;
  SetLength(Steps, Most + 1);
  Depth := -1;
  if (OldN > 0) and (NewN > 0) then
    Depth := Meet;
  if Depth < 0 then
  begin
    Add(Head, OldN, Head, NewN);
    Exit;
  end;

  Gone := nil;
  Come := nil;
  SetLength(Gone, OldN);
  SetLength(Come, NewN);
  X := OldN;
  Y := NewN;
  while Depth > 0 do
  begin
    K := X - Y;
    if Down(Steps[Depth], Depth, K) then
    begin
      X := Steps[Depth][Most + K + 1];
      Y := X - K - 1;
      Come[Y] := True;
    end
    else
    begin
      X := Steps[Depth][Most + K - 1];
      Y := X - K + 1;
      Gone[X] := True;
    end;
    Dec(Depth);
  end;

  I := 0;
  J := 0;
  while (I < OldN) or (J < NewN) do
  begin
    X := I;
    Y := J;
    while (I < OldN) and Gone[I] do
      Inc(I);
    while (J < NewN) and Come[J] do
      Inc(J);
    if (I > X) or (J > Y) then
      Add(Head + X, I - X, Head + Y, J - Y)
    else
    begin
      Inc(I);
      Inc(J);
    end;
  end;
end;

function DiffLines(const AOld, ANew: String; AAround: Integer): TDiffLines;
var
  A, B: TStringArray;
  Parts: TDiffParts;
  N, I, K, From, Till, Shift, Last: Integer;

  procedure Add(AKind: TDiffKind; const AText: String; AOldNo, ANewNo: Integer);
  begin
    if N = Length(DiffLines) then
      SetLength(DiffLines, N * 2 + 64);
    DiffLines[N].Kind := AKind;
    DiffLines[N].Text := AText;
    DiffLines[N].OldNo := AOldNo;
    DiffLines[N].NewNo := ANewNo;
    Inc(N);
  end;

begin
  Result := nil;
  N := 0;
  A := LinesOf(AOld);
  B := LinesOf(ANew);
  { A file that was not there has no line to remove. }
  if AOld = '' then
    A := nil;
  if ANew = '' then
    B := nil;
  Parts := DiffOf(A, B);
  Last := 0;                   // the first line of A that was not shown
  for I := 0 to High(Parts) do
  begin
    Shift := Parts[I].NewFirst - Parts[I].OldFirst;
    From := Parts[I].OldFirst - AAround;
    if From < Last then
      From := Last;
    if From > Last then
      Add(dkGap, '', 0, 0);
    for K := From to Parts[I].OldFirst - 1 do
      Add(dkSame, A[K], K + 1, K + Shift + 1);
    for K := Parts[I].OldFirst to Parts[I].OldFirst + Parts[I].OldCount - 1 do
      Add(dkRemoved, A[K], K + 1, 0);
    for K := Parts[I].NewFirst to Parts[I].NewFirst + Parts[I].NewCount - 1 do
      Add(dkAdded, B[K], 0, K + 1);
    Last := Parts[I].OldFirst + Parts[I].OldCount;
    Shift := Parts[I].NewFirst + Parts[I].NewCount - Last;
    Till := Last + AAround;
    if (I < High(Parts)) and (Till > Parts[I + 1].OldFirst) then
      Till := Parts[I + 1].OldFirst;
    if Till > Length(A) then
      Till := Length(A);
    for K := Last to Till - 1 do
      Add(dkSame, A[K], K + 1, K + Shift + 1);
    Last := Till;
  end;
  if (Parts <> nil) and (Last < Length(A)) then
    Add(dkGap, '', 0, 0);
  SetLength(Result, N);
end;

procedure CountChanges(const AOld, ANew: String; out AAdded, ARemoved: Integer);
var
  L: TDiffLine;
begin
  AAdded := 0;
  ARemoved := 0;
  for L in DiffLines(AOld, ANew, 0) do
    if L.Kind = dkAdded then
      Inc(AAdded)
    else if L.Kind = dkRemoved then
      Inc(ARemoved);
end;

end.
