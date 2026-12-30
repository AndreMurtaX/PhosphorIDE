unit uphosphorcomplete;

{ What to offer at the caret, and when not to offer anything.

  NO LCL IN HERE, ON PURPOSE. Everything below is a decision about a string and a
  column, and `tests/phosphoridetest.lpr` pins every one of them without a window
  -- the same reason `ubreakpoints` is its own unit. The popup, the shortcut and
  the painting are the form's business; the RULES are this unit's, because a rule
  that can only be checked by looking at a list box is a rule nobody checks.

  THE PREFIX IS SCANNED BY THE HIGHLIGHTER'S RULE, NOT BY A LOOSER ONE. A type suffix
  is part of the name -- `left$` is one word, never `left` followed by an operator
  (engine/PhosphorLexer.pas#TLexer.Tokenize, and usynphosphor's own IdentChar /
  SuffixChar sets). Get that wrong and typing `lef`, then accepting `left$`, inserts
  a second `$`: the editor replaced three characters and wrote four.

  COMPLETION DOES NOT FIRE INSIDE A STRING OR A COMMENT, and both are decidable
  from the current line alone. That is not a simplification, it is a property of
  the language: `'` and `rem` run to end of line, nothing else starts a comment,
  and a string that reaches a newline is the hard error `unterminated string`
  rather than a continuation (engine/PhosphorLexer.pas#TLexer.Tokenize). A CALL is
  another matter: it may be written over several lines, and the caller joins them
  first (uphosphorfold.LogicalLine).

  THE PROGRAM'S OWN NAMES COME FROM THE CALLER, who has the outline of every file.
  They win over a built-in of the same name, as they do when the program runs, and
  they keep the spelling they were declared with.

  NOTHING HERE IS INFERRED FROM A COLOUR. usynphosphor:24-31 records that the
  highlighter colours keywords by WORD and not by position, deliberately and
  wrongly -- `next = 5` is a legal assignment in Phosphor -- and says that nothing
  downstream may be built on "a coloured keyword IS a keyword". Completion is
  downstream, so it reads the generated word lists directly and never asks the
  highlighter what it painted.

  THE TIERS ARE NOT DECORATION. Core is always there. A package name exists only
  because the console host links every package, and another host need not. A GUI
  name exists only where a graphical session was reachable when the program
  started. Offering `form@` with the same weight as `println` invites a program
  that runs on its author's desktop and fails on a server, so the tier is carried
  on every row and a caller may cut the list at one.

  MIT License. Copyright (c) 2026 Andre Murta.
}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, uphosphorlang;

type
  { What a candidate is, which decides both its badge and, where two lists hold
    the same word, which one wins. The order matches usynphosphor.ScanIdentifier
    exactly, so the badge in the popup and the colour in the text agree. }
  TCompletionKind = (
    ckOwn,              // the program's: a routine, a maker, a parameter, a local
    ckField,            // what may stand after the dot of a record
    ckOperatorWord,     // and, or, not, mod
    ckLiteral,          // true, false, null
    ckKeyword,          // if, while, print, ...
    ckBuiltinCore,      // always available
    ckBuiltinPackage,   // only where the host links the package
    ckBuiltinGui        // only where a graphical session was reachable
  );

  TCompletionItem = record
    Word: String;           // lower case, suffix included
    Shown: String;          // as the program spells it; Word for the language's own
    Kind: TCompletionKind;
  end;
  TCompletionItems = array of TCompletionItem;

{ The word the caret is inside or immediately after, by the highlighter's rule.

  ACol is 1-based and names the position the caret sits BEFORE, which is what
  SynEdit's CaretX is: with the caret at the end of `lef`, ACol is 4. Answers ''
  when there is no name there, and then AStart is ACol.

  A name that begins with a digit is not a name -- `123` is a number and `1abc`
  is a number followed by one -- so the body's first character is checked against
  the same IdentStart set the scanner uses. }
function PrefixAtCaret(const ALine: String; ACol: Integer;
  out AStart: Integer): String;

{ The whole word the caret is ON or immediately AFTER, by the same rule.

  PrefixAtCaret answers what has been TYPED, so it looks only backwards: with
  the caret in the middle of `println` it says `pri`, which is exactly right for
  a completion list. Go-to-definition asks a different question -- what is this
  word -- and the answer there is `println` wherever in it the caret happens to
  sit. Two questions, two functions, ONE set of character rules: a second copy
  of IdentStart/IdentChar/SuffixChar somewhere else is the defect this unit's
  header already warns about.

  A caret immediately after a type suffix delegates to PrefixAtCaret, because a
  suffix can only be the last character of a name, so there is nothing to the
  right to extend into. }
function WordAtCaret(const ALine: String; ACol: Integer;
  out AStart: Integer): String;

{ Is the caret inside a string literal or a comment, judged from this line only?
  See the unit header for why one line is enough. An unterminated literal counts:
  the program will not compile, and offering `println` in the middle of it helps
  nobody. }
function InLiteralOrComment(const ALine: String; ACol: Integer): Boolean;

{ Every name that begins with APrefix at or below AMaxTier, sorted by word and
  de-duplicated. An empty prefix is everything. The comparison is
  case-insensitive because Phosphor lowercases every identifier as it is scanned
  (engine/PhosphorLexer.pas#TLexer.Tokenize): `PrintLn` and `println` are one word. }
function CompletionCandidates(const APrefix: String;
  AMaxTier: TPhosphorTier): TCompletionItems;

{ The same with the program's own names, which win over a built-in of the same name
  and keep the spelling they were declared with. }
function CompletionCandidates(const APrefix: String; AMaxTier: TPhosphorTier;
  const AOwn: array of String): TCompletionItems;

{ The fields in AFields, `x, y, name$`, that begin with APrefix, sorted. After a dot
  nothing else can stand. }
function FieldCandidates(const APrefix, AFields: String): TCompletionItems;

{ The word to INSERT for a candidate, given what the user actually typed.

  CASE-PRESERVING: the tables are lower case because the lexer is, but the file
  belongs to whoever is typing in it. `PRIN` + `println` gives `PRINTLN`, `Prin`
  gives `Println`, and anything else -- including plain `prin` -- gives the
  table's own spelling. Three rules rather than a general one, because a general
  one would have to guess at `pRiN`. }
function CompletionInsertion(const ATyped, ACandidate: String): String;

{ A short badge for the popup's second column. }
function CompletionKindName(AKind: TCompletionKind): String;

{ Which call the caret is inside, and which argument of it.

  Answers False outside a call, inside a string or a comment, and for a
  parenthesis with no name in front of it -- `(a + b)` is grouping, not a call.
  AArgIndex is 0-based and counts the commas at THIS nesting level, so the caret
  in `mid$(s, 3` is on argument 1.

  NESTED CALLS ANSWER THE INNERMOST ONE, which is the only useful answer while
  typing: in `left$(mid$(s, 2), 4` the thing being filled in is mid$'s second
  argument, and telling the user about left$ would be describing a call they
  finished thinking about. }
function CallAtCaret(const ALine: String; ACol: Integer;
  out AName: String; out AArgIndex: Integer): Boolean;

{ One signature, rendered for a person: ('mid$', '$nn', 1) gives
  `mid$(string, [number], number)`.

  THE BRACKETS MARK WHERE THE CARET IS, and are the only thing AArgIndex is for.
  A signature with fewer arguments than that index is rendered unmarked, because
  it no longer matches what is being typed and saying so by marking nothing is
  quieter than hiding the row.

  THE KINDS ARE ALL THERE IS. Phosphor's registry stores argument KINDS and no
  parameter names, so there are none to show; inventing some here would be a
  hand-typed copy of a fact from the other repository. `%` renders as `int%`
  rather than as `number` because that is the distinction it carries: an exact
  int% that does not widen. }
function SignatureText(const AName, ACodes: String; AArgIndex: Integer): String;

implementation

const
  { Deep enough for anything a person writes on one line, and bounded because a
    line is an input: a thousand open parentheses must not grow an array a
    thousand times. Past the cap the answer is simply "no call", which is what
    it already is for a line nobody could read. }
  MaxCallDepth = 32;

  IdentStart = ['A'..'Z', 'a'..'z', '_'];
  IdentChar = ['A'..'Z', 'a'..'z', '0'..'9', '_'];
  SuffixChar = ['$', '%', '@', '?'];

function CompletionKindName(AKind: TCompletionKind): String;
begin
  case AKind of
    ckOwn: Result := 'yours';
    ckField: Result := 'field';
    ckOperatorWord: Result := 'operator';
    ckLiteral: Result := 'literal';
    ckKeyword: Result := 'keyword';
    ckBuiltinCore: Result := 'core';
    ckBuiltinPackage: Result := 'package';
  else
    Result := 'gui';
  end;
end;

function PrefixAtCaret(const ALine: String; ACol: Integer;
  out AStart: Integer): String;
var
  Last, I, BodyEnd, BodyStart: Integer;
begin
  Result := '';
  AStart := ACol;
  if (ACol < 2) or (ACol > Length(ALine) + 1) then
    Exit;

  Last := ACol - 1;
  I := Last;
  { THE SUFFIX CAN ONLY BE THE LAST CHARACTER, so it is stepped over once and
    never looked for again: `a$b` is `a$` then `b`, two words, which is what the
    scanner makes of it too. }
  if ALine[I] in SuffixChar then
    Dec(I);
  BodyEnd := I;

  while (I >= 1) and (ALine[I] in IdentChar) do
    Dec(I);
  BodyStart := I + 1;

  if BodyStart > BodyEnd then
    Exit;
  if not (ALine[BodyStart] in IdentStart) then
    Exit;

  AStart := BodyStart;
  Result := Copy(ALine, BodyStart, Last - BodyStart + 1);
end;

function WordAtCaret(const ALine: String; ACol: Integer;
  out AStart: Integer): String;
var
  Len, Left, Right: Integer;
begin
  Result := '';
  AStart := ACol;
  Len := Length(ALine);
  if (ACol < 1) or (ACol > Len + 1) then
    Exit;

  { Just past a finished name: `left$|`. There is no right-hand side to find. }
  if (ACol >= 2) and (ALine[ACol - 1] in SuffixChar) then
  begin
    Result := PrefixAtCaret(ALine, ACol, AStart);
    Exit;
  end;

  Left := ACol - 1;
  while (Left >= 1) and (ALine[Left] in IdentChar) do
    Dec(Left);
  Inc(Left);

  Right := ACol;
  while (Right <= Len) and (ALine[Right] in IdentChar) do
    Inc(Right);
  if (Right <= Len) and (ALine[Right] in SuffixChar) then
    Inc(Right);

  if Right <= Left then
    Exit;
  { A name that begins with a digit is not a name: `1abc` is a number and then
    one, which is what the scanner makes of it too. }
  if not (ALine[Left] in IdentStart) then
    Exit;

  AStart := Left;
  Result := Copy(ALine, Left, Right - Left);
end;

function InLiteralOrComment(const ALine: String; ACol: Integer): Boolean;
var
  I, Start, Len: Integer;
  InStr: Boolean;
  Word: String;
begin
  Result := False;
  InStr := False;
  Len := Length(ALine);
  I := 1;
  { Only what is STRICTLY BEFORE the caret decides. A caret sitting on the
    opening quote is not in the string yet; one character further in, it is. }
  while (I < ACol) and (I <= Len) do
  begin
    if InStr then
    begin
      { A BACKSLASH EATS THE NEXT CHARACTER WHATEVER IT IS, including a quote --
        that is the rule the highlighter paints a bad escape by, and skipping it
        here is what stops `"a\""` from reading as a closed literal. }
      if ALine[I] = '\' then
        Inc(I)
      else if ALine[I] = '"' then
        InStr := False;
      Inc(I);
    end
    else if ALine[I] = '"' then
    begin
      InStr := True;
      Inc(I);
    end
    else if ALine[I] = '''' then
      { To end of line, and there is no way back. }
      Exit(True)
    else if ALine[I] in IdentStart then
    begin
      Start := I;
      while (I <= Len) and (ALine[I] in IdentChar) do
        Inc(I);
      if (I <= Len) and (ALine[I] in SuffixChar) then
        Inc(I);
      { `rem` is the LEXER's, not the parser's: it swallows the rest of the line
        the moment it sees it, and `remark` is an ordinary identifier
        (engine/PhosphorLexer.pas#TLexer.Tokenize). Scanning the whole word
        rather than matching three characters is the difference. }
      Word := LowerCase(Copy(ALine, Start, I - Start));
      if Word = 'rem' then
        Exit(True);
    end
    else
      Inc(I);
  end;
  Result := InStr;
end;

{ ---------------------------------------------------------- the candidates - }

procedure AddList(var AItems: TCompletionItems; var ACount: Integer;
  const AWords: TPhosphorWordList; AKind: TCompletionKind;
  const APrefix: String);
var
  I, N: Integer;
begin
  N := Length(APrefix);
  for I := 0 to High(AWords) do
  begin
    { The lists are lower case already and APrefix arrives lowered, so this is a
      plain compare rather than a case-insensitive one -- and a plain compare is
      what keeps a 1198-name scan from being noticeable. }
    if (N > 0) and (Copy(AWords[I], 1, N) <> APrefix) then
      Continue;
    if ACount = Length(AItems) then
      SetLength(AItems, Length(AItems) * 2 + 32);
    AItems[ACount].Word := AWords[I];
    AItems[ACount].Shown := AWords[I];
    AItems[ACount].Kind := AKind;
    Inc(ACount);
  end;
end;

procedure AddOwn(var AItems: TCompletionItems; var ACount: Integer;
  const AName: String; AKind: TCompletionKind; const APrefix: String);
var
  Folded: String;
begin
  Folded := LowerCase(AName);
  if (Folded = '') or (Copy(Folded, 1, Length(APrefix)) <> APrefix) then
    Exit;
  if ACount = Length(AItems) then
    SetLength(AItems, Length(AItems) * 2 + 32);
  AItems[ACount].Word := Folded;
  AItems[ACount].Shown := AName;
  AItems[ACount].Kind := AKind;
  Inc(ACount);
end;

function CompletionCandidates(const APrefix: String;
  AMaxTier: TPhosphorTier): TCompletionItems;
begin
  Result := CompletionCandidates(APrefix, AMaxTier, []);
end;

procedure SortItems(var AItems: TCompletionItems); forward;

function FieldCandidates(const APrefix, AFields: String): TCompletionItems;
var
  Count, I: Integer;
  L: TStringList;
begin
  Result := nil;
  Count := 0;
  L := TStringList.Create;
  try
    L.Delimiter := ',';
    L.DelimitedText := AFields;
    for I := 0 to L.Count - 1 do
      AddOwn(Result, Count, L[I], ckField, LowerCase(APrefix));
  finally
    L.Free;
  end;
  SetLength(Result, Count);
  SortItems(Result);
end;

function CompletionCandidates(const APrefix: String; AMaxTier: TPhosphorTier;
  const AOwn: array of String): TCompletionItems;
var
  Items: TCompletionItems;
  Count, I: Integer;
  Pref: String;
begin
  Pref := LowerCase(APrefix);
  Items := nil;
  Count := 0;

  for I := 0 to High(AOwn) do
    AddOwn(Items, Count, AOwn[I], ckOwn, Pref);
  { In the precedence usynphosphor.ScanIdentifier uses, so that when two lists
    hold one word the badge agrees with the colour. }
  AddList(Items, Count, PhosphorOperatorWords, ckOperatorWord, Pref);
  AddList(Items, Count, PhosphorLiteralWords, ckLiteral, Pref);
  AddList(Items, Count, PhosphorKeywords, ckKeyword, Pref);
  AddList(Items, Count, PhosphorBuiltins(ptCore), ckBuiltinCore, Pref);
  if AMaxTier >= ptPackage then
    AddList(Items, Count, PhosphorBuiltins(ptPackage), ckBuiltinPackage, Pref);
  if AMaxTier >= ptGui then
    AddList(Items, Count, PhosphorBuiltins(ptGui), ckBuiltinGui, Pref);
  SetLength(Items, Count);
  SortItems(Items);
  Result := Items;
end;

procedure SortItems(var AItems: TCompletionItems);
var
  Count, I, J: Integer;
  Tmp: TCompletionItem;
begin
  { Insertion sort by word. Each source list is already sorted, so this is close
    to its best case, and the whole array is at most 1198 rows on an empty
    prefix -- which is the one case a person never sees, because they pressed
    Ctrl+Space having typed something. }
  for I := 1 to High(AItems) do
  begin
    Tmp := AItems[I];
    J := I - 1;
    while (J >= 0) and (AItems[J].Word > Tmp.Word) do
    begin
      AItems[J + 1] := AItems[J];
      Dec(J);
    end;
    AItems[J + 1] := Tmp;
  end;

  { De-duplicate, keeping the FIRST of an equal run -- which after a stable sort
    is the one the precedence above put first. }
  Count := 0;
  for I := 0 to High(AItems) do
    if (Count = 0) or (AItems[Count - 1].Word <> AItems[I].Word) then
    begin
      AItems[Count] := AItems[I];
      Inc(Count);
    end;
  SetLength(AItems, Count);
end;

function CompletionInsertion(const ATyped, ACandidate: String): String;
var
  I: Integer;
  AllUpper: Boolean;
begin
  Result := ACandidate;
  if ATyped = '' then
    Exit;

  AllUpper := True;
  for I := 1 to Length(ATyped) do
    if ATyped[I] in ['a'..'z'] then
    begin
      AllUpper := False;
      Break;
    end;
  { ALL CAPS ONLY COUNTS IF THERE WAS A LETTER TO CAPITALISE. `x$` has none, and
    answering PRINTLN to it would be reading a shout into punctuation. }
  if AllUpper then
  begin
    for I := 1 to Length(ATyped) do
      if ATyped[I] in ['A'..'Z'] then
        Exit(UpperCase(ACandidate));
    Exit;
  end;

  if (ATyped[1] in ['A'..'Z']) then
    Result := UpperCase(Copy(ACandidate, 1, 1)) + Copy(ACandidate, 2, MaxInt);
end;

function CallAtCaret(const ALine: String; ACol: Integer;
  out AName: String; out AArgIndex: Integer): Boolean;
var
  I, Len, Depth, Start: Integer;
  InStr: Boolean;
  Word: String;
  Names: array[0..MaxCallDepth - 1] of String;
  Commas: array[0..MaxCallDepth - 1] of Integer;
  Pending: String;
begin
  Result := False;
  AName := '';
  AArgIndex := 0;
  Depth := 0;
  InStr := False;
  Pending := '';
  { BOTH STACKS ARE CLEARED, and the compiler is why rather than the logic.

    A slot is WRITTEN at `(` under `Depth < MaxCallDepth` and READ at the end
    under `Depth > 0` and `Depth <= MaxCallDepth`, so no read can reach a slot no
    write reached -- but `Inc(Depth)` is unconditional, the three guards are in
    three different places, and nothing composes them for the reader or for FPC.
    At `-O3` it says so: warnings 5036 and 5089, `Commas` and `Names` "does not
    seem to be initialized", 2026-09-17, the first time this repository built in
    Release mode on Linux. The Default mode had never mentioned it because that
    flow analysis only runs optimised.

    Clearing them is not silencing the warning. An invariant that holds because
    three guards agree is one edit away from not holding, and `Names` is an array
    of MANAGED values -- reading one that was never written is a different class
    of wrong from reading a stale integer. Thirty-two assignments, once per
    signature-help query, against a popup that only appears while somebody types. }
  for I := 0 to MaxCallDepth - 1 do
  begin
    Names[I] := '';
    Commas[I] := 0;
  end;
  Len := Length(ALine);
  I := 1;

  while (I < ACol) and (I <= Len) do
  begin
    if InStr then
    begin
      if ALine[I] = '\' then
        Inc(I)
      else if ALine[I] = '"' then
        InStr := False;
      Inc(I);
      Continue;
    end;

    case ALine[I] of
      '"':
        begin
          InStr := True;
          Pending := '';
          Inc(I);
        end;
      '''':
        { A comment to end of line: there is no call to be inside any more. }
        Exit;
      '(':
        begin
          if Depth < MaxCallDepth then
          begin
            { The name is whatever identifier ended immediately before the
              parenthesis -- `Pending` is cleared by anything else, so
              `foo (` and `foo` then `+ (` both leave it empty, and neither is
              a call this can name. }
            Names[Depth] := Pending;
            Commas[Depth] := 0;
          end;
          Inc(Depth);
          Pending := '';
          Inc(I);
        end;
      '[', '{':
        { A LEVEL OF ITS OWN, with a mark that no name can be: the commas of
          `price([1, 2, 3], ` separate the items of the list, not the arguments. }
        begin
          if Depth < MaxCallDepth then
          begin
            Names[Depth] := '[';
            Commas[Depth] := 0;
          end;
          Inc(Depth);
          Pending := '';
          Inc(I);
        end;
      ')', ']', '}':
        begin
          if Depth > 0 then
            Dec(Depth);
          Pending := '';
          Inc(I);
        end;
      ',':
        begin
          if (Depth > 0) and (Depth <= MaxCallDepth) then
            Inc(Commas[Depth - 1]);
          Pending := '';
          Inc(I);
        end;
      ' ', #9:
        { SPACE DOES NOT CLEAR THE NAME. `mid$ (s, 1)` is the same call as
          `mid$(s, 1)`, and a popup that vanishes when somebody types a space is
          a popup that looks broken. Anything else does clear it. }
        Inc(I);
    else
      if ALine[I] in IdentStart then
      begin
        Start := I;
        while (I <= Len) and (ALine[I] in IdentChar) do
          Inc(I);
        if (I <= Len) and (ALine[I] in SuffixChar) then
          Inc(I);
        Word := LowerCase(Copy(ALine, Start, I - Start));
        if Word = 'rem' then
          Exit;
        Pending := Word;
      end
      else
      begin
        Pending := '';
        Inc(I);
      end;
    end;
  end;

  if InStr or (Depth > MaxCallDepth) then
    Exit;
  { In a list, the call it is an argument of. }
  while (Depth > 0) and (Names[Depth - 1] = '[') do
    Dec(Depth);
  if Depth = 0 then
    Exit;
  if Names[Depth - 1] = '' then
    Exit;

  AName := Names[Depth - 1];
  AArgIndex := Commas[Depth - 1];
  Result := True;
end;

function SignatureText(const AName, ACodes: String; AArgIndex: Integer): String;
var
  I: Integer;
  Part: String;
begin
  Result := AName + '(';
  for I := 1 to Length(ACodes) do
  begin
    case ACodes[I] of
      'n': Part := 'number';
      '%': Part := 'int%';
      '$': Part := 'string';
      '@': Part := 'handle';
      '?': Part := 'bool';
    else
      { Not a code this editor knows. Shown as itself rather than swallowed:
        a signature the generator extracted and this cannot name is a thing to
        notice, and Phosphor is where it would have been added. }
      Part := ACodes[I];
    end;
    if I - 1 = AArgIndex then
      Part := '[' + Part + ']';
    if I > 1 then
      Result := Result + ', ';
    Result := Result + Part;
  end;
  Result := Result + ')';
end;

end.
