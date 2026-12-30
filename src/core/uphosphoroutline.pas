unit uphosphoroutline;

{ The functions, subs and types in a buffer, and where a name is defined.

  WHAT CHANGED ON 2026-12-30. This read `function`, and one line of it. The language
  has had `sub`, `type` and default values since 2026-12-28, and a header that goes on
  in the lines below since 2026-12-30 ("The header of a routine" in Phosphor's language
  reference has the grammar, written for tools that read Phosphor). So a header is now
  read token by token, by THeader, across lines. Where a line begins inside a bracket
  or a type is the walk's to know, as everything about position is.

  NO LCL IN HERE, for the reason `ubreakpoints`, `uphosphorcomplete` and
  `ufindinfiles` have none: every decision below is about characters, columns and
  line numbers, and `tests/phosphoridetest.lpr` pins all of them without a
  window. The pane, the timer and the jump are the form's business.

  THIS IS A SCANNER AND NOT A PARSER, AND THAT IS A TRADE WITH A BILL ATTACHED.
  Phosphor's lexer has no keyword table at all: every keyword reaches the parser
  as an ordinary identifier and is decided by POSITION
  (engine/PhosphorLexer.pas#TLexer.Tokenize), so `then = 5` is a legal assignment and
  `function if(a)` is a legal definition of a function called `if` -- both
  measured against the real host on 2026-09-16. A scanner that reads a word and
  concludes "this is the keyword" is therefore wrong about some legal program,
  and nothing can fix that short of being the compiler.

  The trade is the one `usynphosphor` already records for colour, and it is
  acceptable here for the same reason and ONLY for that reason: being wrong costs
  a spurious row in a list, or a jump that goes somewhere unhelpful. So --

      NOTHING IN THIS UNIT MAY BE USED BY ANY CODE PATH THAT CHANGES A BUFFER.

  No reformat, no reindent, no rename. Being wrong about a rare legal program
  may cost a row in a list; it may never cost a character of somebody's file.

  FOLDING IS A THIRD THING AND IT IS NOT DECIDED HERE. It changes no character
  but it HIDES lines, which `docs/roadmap.md` item 17 weighed at length and
  answered "only on a structural scanner, and only because a fold is visible and
  reversible". That item was taken up, and `uphosphorfold` is where it landed --
  with its own paragraph about what it gets wrong, as this one owed it. Since
  item 18 the debt runs the other way as well: that unit is where THIS one's
  statement-position rule lives now.

  WHAT WAS MEASURED RATHER THAN ASSUMED. Every one of these was compiled and run
  against `bin/phosphor.exe` on 2026-09-16, because each one breaks the obvious
  scanner -- the one that takes the first word of a line:

    - `x = 1 : function f()` is legal. A definition begins a STATEMENT, not a
      line (engine/PhosphorCompiler.pas#TPhosphorCompiler.ParseStatementBody
      dispatches it, beneath ParseStatement), and `:` is what separates two of them
      (engine/PhosphorCompiler.pas#TPhosphorCompiler.Compile).
    - `if x > 0 then function f()` and `... else function f()` are legal too, so
      `then` and `else` open a statement as surely as `:` does.
    - `head: function a%() return 1 : end function : function b%() return 2 :
      end function` is ONE legal line holding TWO complete definitions, and it
      runs. A scanner that stops at the first match per line finds half of it.
    - `10 function h()` is legal, and so are `x = 1 : 20 function h()` and
      `setup: 30 function pick$(a$)`: a label may begin wherever a statement may
      begin AT PROGRAM LEVEL, which the compiler's own comment enumerates as a
      line's start, after a `:`, after a numeric label and after a named one
      (engine/PhosphorCompiler.pas#TPhosphorCompiler.Compile). The first version
      of this unit asked the narrower question -- is this the first token of the
      line -- and lost both of those definitions.

      BUT THAT ENUMERATION IS THE NAMED-LABEL READER'S, and reading it as the
      integer's costs a definition that does not exist. The numeric label is a
      different branch (engine/PhosphorCompiler.pas#TPhosphorCompiler.Compile) and it
      runs ONCE per turn of the statement loop, so `10 20 function f()` is refused
      with `expected end of line` while `10 head: function f()` and
      `head: 10 function f()` both compile. Measured 2026-09-17, after this paragraph
      had said otherwise since it was written. But `if x > 0 then 20 function f()` is
      REFUSED (`expected end of line`), because `then` opens a statement and not a
      program-level one. That is the whole reason the walk reports WHY it is at a
      statement position and not merely that it is -- and until item 18 this unit was
      the only one of the two scanners that asked, which is how the fold gutter came
      to open a block here for a definition this pane did not list.
    - `end function`, two words, is the same token as `endfunction` -- the lexer
      merges them, but ONLY when they are adjacent, so an `end` at the end of one
      line and a `function` at the start of the next is not a terminator
      (engine/PhosphorLexer.pas#TLexer.MergeCompoundKeywords, verified: it
      reports the next definition as a nested one).
    - `function m%()`, `n?()`, `o@()` and `g$()` are all legal: the type suffix
      is part of the name (engine/PhosphorLexer.pas#TLexer.Tokenize) and it is
      the only declaration of a return type the language has.
    - `FUNCTION Upper()` ... `END FUNCTION` is legal: the lexer lowercases every
      identifier as it scans (engine/PhosphorLexer.pas#TLexer.Tokenize). So the
      name is matched folded and shown as the user typed it, because the fold is
      the language's and the spelling is theirs.
    - `rem function ghost()`, `' function ghost()` and `println "function
      ghost()"` define nothing. Comments run to end of line and a string that
      reaches one is a hard error rather than a continuation.

  AND ARITY IS PART OF THE ANSWER, which is the finding that decides what
  FindOutlineFunc takes. `function len(a, b)` beside a call to `len("abcd")`
  does NOT shadow the built-in: the host resolves a call by name AND argument
  count, so that call prints 4 and `len(1, 2)` prints 99. Measured. A go-to
  definition that matches on the name alone therefore sends the caret,
  confidently, into a function the call never reaches.

  AND THE RULE ITSELF IS NOT HERE ANY MORE, which is roadmap item 18. Where a
  statement may begin, how `end if` becomes one token, what a string and a
  comment hide -- all of that is `uphosphorfold.TLineWalk`, and this unit is one
  of its two consumers. It used to be a second copy, and the two had already
  drifted: this one tracked whether a statement position was a PROGRAM-LEVEL
  one, so that an integer after `then` closes it, and the folder did not. The
  cost was small and the direction of travel was not, so the copy was removed
  rather than corrected.

  WHAT THE TWO CONSUMERS DO NOT SHARE is what they make of the answer, and that
  is deliberate. A block that opens and closes on one line folds NOTHING, so the
  folder drops the pair -- while `function f(n) return n endfunction` on one
  line IS a definition, is callable, and must still appear here.

  WHAT IS DELIBERATELY ABSENT. Labels (`setup:`, `10`) are not collected and
  `gosub`/`goto` targets are not resolved. They are a second table in the compiler
  that never consults the function table, they would need a reserved-word test
  this repository does not extract, and the roadmap item asks about functions. An
  absence that is written down beats a jump that is wrong and looks right.

  MIT License. Copyright (c) 2026 Andre Murta.
}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, uphosphorfold;

const
  { A buffer with more definitions than this is not a program anybody is reading
    an outline of. The bound is here because a buffer is an input. }
  MaxOutlineFuncs = 4096;

type
  TOutlineKind = (okFunction, okSub, okType);

  TOutlineFunc = record
    Kind: TOutlineKind;
    { Folded, suffix included -- the form a call is matched against. For
      `type enemy` it is `enemy@`, the function that makes one. }
    Name: String;
    { As the user typed it. The fold is the language's; the spelling is theirs,
      and a list that renamed their functions to lower case would be lying about
      their file. }
    Display: String;
    { The parameters as written, `amount, count = 1`, or '' for none. For a type,
      its fields. Items has them one by one, and Names their names alone, spelled as
      they are there: completion writes them. }
    Params: String;
    Items: array of String;
    Names: String;
    { The names of its `local`s and constants, `acc, i`, or ''. They stand in
      the header, which ends at the first statement
      (engine/PhosphorCompiler.pas#TPhosphorCompiler.DeclareHeader). It is here so that
      F12 can tell a function's own name from a function of the same name somewhere
      else in the file. }
    Locals: String;
    { How many there are: 0 for `()`, and -1 when there is no parameter
      list at all, or one that does not close -- which is what `function f` looks
      like for the second it takes to type the rest, and which the compiler refuses. }
    ParamCount: Integer;
    { The fewest a call may pass; the rest have default values. }
    Required: Integer;
    Line: Integer;       // 1-based, the line the `function` word is on
    HeadEnd: Integer;    // the line its parameter list ends on, or reached so far
    Column: Integer;     // 1-based BYTE column where the NAME starts
    EndLine: Integer;    // 1-based line of its terminator, or 0 if unterminated
    Nested: Boolean;     // opened while another was still open
  end;
  TOutlineFuncs = array of TOutlineFunc;

  { One `include "lib/shapes.bas"`. Column and Size are the string's, quotes and
    all. }
  TIncludeLine = record
    Name: String;
    Line, Column, Size: Integer;
  end;
  TIncludeLines = array of TIncludeLine;

{ Every definition in the buffer, in SOURCE ORDER.

  ALines is the LOGICAL buffer -- `TSynEdit.Lines`, never the viewed one -- for
  the same reason breakpoints and diagnostics are: every line number this editor
  passes around is a logical one. }
function ScanOutline(ALines: TStrings): TOutlineFuncs;

{ The same over one string, splitting on #10 and dropping a trailing #13. It
  exists so that a test fixture is a literal rather than a file. }
function ScanOutlineText(const AText: String): TOutlineFuncs;

{ Every `include` in the buffer, in order. It is a word only at the top level and
  before a string (engine/PhosphorCompiler.pas#TPhosphorCompiler.ParseInclude). }
function ScanIncludes(ALines: TStrings): TIncludeLines;

{ `twice%(n%)`, `noargs()`, `sub greet(who$)`, `type enemy (x, y)`, or `half` for a
  header with no parameter list yet. }
function OutlineRowText(const AFunc: TOutlineFunc): String;

{ Can a call with AArgCount arguments reach it? A negative count is "the call site
  does not say", and any will do. }
function TakesArgs(const AFunc: TOutlineFunc; AArgCount: Integer): Boolean;

{ The parameters for the balloon, with the one at AArgIndex marked as
  uphosphorcomplete.SignatureText marks it: `price(amount, [count = 1])`. '' when
  the list is not known. }
function FuncSignature(const AFunc: TOutlineFunc; AArgIndex: Integer): String;

{ The index of the first definition of AName taking AArgCount parameters, or -1.

  FIRST IN SOURCE ORDER, because that is what the host does: it walks its own
  registration table and takes the first match, so a file defining `pick()`
  twice runs the first one and an editor that jumped to the second would be
  pointing at code that never executes.

  AArgCount = -1 means "any arity", and answers the first definition of the name.
  Use it when the call site does not say -- which is most of the time a name is
  merely mentioned rather than called. }
function FindOutlineFunc(const AFuncs: TOutlineFuncs; const AName: String;
  AArgCount: Integer): Integer;

{ How many definitions of AName there are, at any arity. }
function CountOutlineFunc(const AFuncs: TOutlineFuncs; const AName: String): Integer;

{ `1, 2 or 3` -- the arities AName is defined at, for a message that has to say
  why a call did not resolve. '' when there are none. }
function OutlineArities(const AFuncs: TOutlineFuncs; const AName: String): String;

{ Is AName one of AFunc's own parameters or locals?

  It is what tells a name that is a VARIABLE HERE from a function of the same
  name elsewhere in the file. `function g(n)` with a `function n()` further down
  is legal, and inside g the word `n` is the parameter -- so a go-to-definition
  that jumped to `function n()` would be a confident wrong answer about the one
  thing it is supposed to be right about.

  It does NOT decide calls. A parameter shadows a name as a VALUE; a call is
  resolved against the function tables and never against the locals, so `len(s)`
  inside a function whose parameter is called `len` still calls the built-in. }
function IsParamOrLocal(const AFunc: TOutlineFunc; const AName: String): Boolean;

{ Is it in a list of names as TOutlineFunc has them? In any case. }
function NameListed(const AList, AName: String): Boolean;

{ The innermost definition whose body contains ALine, or -1. An unterminated
  definition runs to the end of the buffer, which is what it looks like on
  screen. }
function FuncAtLine(const AFuncs: TOutlineFuncs; ALine: Integer): Integer;

{ How many arguments the call whose name ENDS at byte column ANameEnd is being
  passed, counting on this line only.

  ANameEnd is the column just past the last character of the name, which is what
  WordAtCaret's start plus its length gives. Answers -1 when what follows is not
  a call at all, and -1 again when the parentheses do not close on this line --
  and that second one is not a limitation worth removing: a call cannot span
  lines in Phosphor (`println f(1,` then `2)` is `unexpected token in
  expression`, measured), so an unclosed paren means the line is still being
  typed and the arity is genuinely not known yet.

  WHITESPACE BEFORE THE PARENTHESIS IS SKIPPED, and the first version of this did not
  skip it, on a rule the language does not have. `FLex.Peek().Kind = tkLParen`
  (engine/PhosphorCompiler.pas#TPhosphorCompiler.ParsePrimary) is a test on the TOKEN
  STREAM, and the lexer has already thrown the spaces away: `println f (7)` prints 70.
  Measured on 2026-09-16, after a review said so and the host agreed with the review. }
function CallArgCount(const ALine: String; ANameEnd: Integer): Integer;

implementation

function AddFunc(var AFuncs: TOutlineFuncs; const AFunc: TOutlineFunc): Integer;
begin
  Result := Length(AFuncs);
  if Result >= MaxOutlineFuncs then
    Exit(-1);
  SetLength(AFuncs, Result + 1);
  AFuncs[Result] := AFunc;
end;

procedure AddName(var AList: String; const AName: String);
begin
  if AList <> '' then
    AList := AList + ', ';
  AList := AList + AName;
end;

type
  { Where in a definition the scan is. A header may take many lines, so this
    outlives one. }
  THeaderPart = (
    hpNone,
    hpName,       // the name is read; a parenthesis should follow
    hpParams,     // between the parentheses
    hpGap,        // after them: `local`, `const`, a separator, or the body
    hpNames,      // in the list of a `local` or a `const`
    hpFields      // in a type
  );

  { One definition being read. }
  THeader = object
    Part: THeaderPart;
    F: TOutlineFunc;
    { The item being read: a parameter or a field, `count = 1`. }
    ItemText, ItemName: String;
    ItemValued: Boolean;
    PieceFrom, PieceTo: Integer;      // the part of it on this line
    { In hpNames. }
    AfterName, InValue, ValueEnded: Boolean;
    procedure BeginDefinition(const AFunc: TOutlineFunc; APart: THeaderPart);
    procedure FlushPiece(const ALine: String);
    procedure EndItem(const ALine: String);
    procedure AddToItem(const AWalk: TLineWalk; ALevel: Integer);
    { True when the token was the header's; False hands it to the scan. }
    function Take(var AWalk: TLineWalk; ALineNo: Integer): Boolean;
    procedure BeginLine(const AWalk: TLineWalk);
    procedure EndLine(const AWalk: TLineWalk);
  end;

procedure THeader.BeginDefinition(const AFunc: TOutlineFunc; APart: THeaderPart);
begin
  Part := APart;
  F := AFunc;
  ItemText := '';
  ItemName := '';
  ItemValued := False;
  PieceFrom := 0;
  PieceTo := 0;
end;

procedure THeader.FlushPiece(const ALine: String);
begin
  if PieceFrom = 0 then
    Exit;
  { A line break in a list is a space, and so is a comment. }
  if ItemText <> '' then
    ItemText := ItemText + ' ';
  ItemText := ItemText + Copy(ALine, PieceFrom, PieceTo - PieceFrom);
  PieceFrom := 0;
end;

procedure THeader.EndItem(const ALine: String);
begin
  FlushPiece(ALine);
  SetLength(F.Items, Length(F.Items) + 1);
  F.Items[High(F.Items)] := ItemText;
  F.ParamCount := Length(F.Items);
  AddName(F.Params, ItemText);
  if ItemName <> '' then
    AddName(F.Names, ItemName);
  { Once one has a value, all after it do; and every field of a type is optional. }
  if (F.Kind <> okType) and not ItemValued then
    F.Required := F.ParamCount;
  ItemText := '';
  ItemName := '';
  ItemValued := False;
end;

{ The word as the person wrote it. The walk folds, and joins `end if` into one. }
function Spelled(const AWalk: TLineWalk): String;
begin
  Result := Copy(AWalk.Line, AWalk.Col, AWalk.Size);
  if LowerCase(Result) <> AWalk.Word then
    Result := AWalk.Word;
end;

procedure THeader.AddToItem(const AWalk: TLineWalk; ALevel: Integer);
begin
  if (PieceFrom = 0) and (ItemText = '') and (AWalk.Token = wtWord) then
    ItemName := Spelled(AWalk);
  if (AWalk.Token = wtSymbol) and (AWalk.Word = '=') and (AWalk.Depth = ALevel) then
    ItemValued := True;
  if PieceFrom = 0 then
    PieceFrom := AWalk.Col;
  PieceTo := AWalk.Col + AWalk.Size;
end;

function THeader.Take(var AWalk: TLineWalk; ALineNo: Integer): Boolean;
var
  Symbol: String;
begin
  Result := True;
  Symbol := '';
  if AWalk.Token = wtSymbol then
    Symbol := AWalk.Word;

  case Part of
    hpName:
      begin
        if Symbol = '(' then
        begin
          Part := hpParams;
          F.ParamCount := 0;
          Exit;
        end;
        Part := hpNone;
      end;

    hpParams:
      begin
        F.HeadEnd := ALineNo;
        if AWalk.Depth = 0 then
        begin
          if (Length(F.Items) > 0) or (ItemText <> '') or (PieceFrom > 0) then
            EndItem(AWalk.Line);
          Part := hpGap;
        end
        { AT THIS LEVEL ONLY. `f(a = g(1, 2))` has ONE parameter. }
        else if (Symbol = ',') and (AWalk.Depth = 1) then
          EndItem(AWalk.Line)
        else
          AddToItem(AWalk, 1);
        Exit;
      end;

    hpFields:
      begin
        if (AWalk.Token = wtWord) and (AWalk.Word = 'endtype') and (AWalk.Depth = 0) then
        begin
          if (ItemText <> '') or (PieceFrom > 0) then
            EndItem(AWalk.Line);
          F.EndLine := ALineNo;
          AWalk.InType := False;
          Part := hpNone;
        end
        else if ((Symbol = ',') or (Symbol = ':')) and (AWalk.Depth = 0) then
        begin
          if (ItemText <> '') or (PieceFrom > 0) then
            EndItem(AWalk.Line);
        end
        else
          AddToItem(AWalk, 0);
        Exit;
      end;

    hpNames:
      if InValue then
      begin
        if AWalk.Depth > 0 then
          Exit;
        if Symbol = ',' then
        begin
          InValue := False;
          AfterName := False;
          Exit;
        end;
        { A VALUE ENDS WHERE AN OPERAND FOLLOWS AN OPERAND, which is how the
          compiler ends it too
          (engine/PhosphorCompiler.pas#TPhosphorCompiler.DeclareHeader). }
        if (Symbol = '') and ValueEnded and not IsWordOperator(AWalk.Word) then
          Part := hpGap
        else if Symbol = ':' then
          Part := hpGap
        else
        begin
          ValueEnded := (Symbol = ')') or (Symbol = ']') or (Symbol = '}') or
            ((Symbol = '') and not IsWordOperator(AWalk.Word));
          Exit;
        end;
      end
      else if AfterName then
      begin
        AfterName := False;
        if Symbol = ',' then
          Exit;
        if Symbol = '=' then
        begin
          InValue := True;
          ValueEnded := False;
          Exit;
        end;
        Part := hpGap;
      end
      else
      begin
        if AWalk.Token = wtWord then
        begin
          AddName(F.Locals, Spelled(AWalk));
          AfterName := True;
          Exit;
        end;
        Part := hpGap;
      end;
  end;

  if Part = hpGap then
  begin
    if Symbol = ':' then
      Exit;
    { ONLY WHEN A NAME FOLLOWS: `local = 3` is a statement, the first one. }
    if (AWalk.Token = wtWord) and (WalkNameFollows(AWalk) <> '') and
       ((AWalk.Word = 'local') or (AWalk.Word = 'const')) then
    begin
      Part := hpNames;
      AfterName := False;
      InValue := False;
      Exit;
    end;
    Part := hpNone;
  end;
  Result := False;
end;

procedure THeader.BeginLine(const AWalk: TLineWalk);
begin
  { A list whose parenthesis was let go of, or a type: see uphosphorfold's rules 8
    and 9. How many parameters it will have is not known, which is not "none". }
  if (Part = hpParams) and (AWalk.Depth = 0) then
  begin
    F.ParamCount := -1;
    F.Required := 0;
    F.Params := '';
    F.Items := nil;
    Part := hpNone;
  end
  else if (Part = hpFields) and not AWalk.InType then
    Part := hpNone;
end;

procedure THeader.EndLine(const AWalk: TLineWalk);
begin
  case Part of
    hpName: Part := hpNone;
    hpParams: FlushPiece(AWalk.Line);
    hpNames: if AWalk.Depth = 0 then Part := hpGap;
    hpFields:
      begin
        FlushPiece(AWalk.Line);
        if (AWalk.Depth = 0) and (ItemText <> '') then
          EndItem(AWalk.Line);
      end;
  end;
end;

function ScanOutline(ALines: TStrings): TOutlineFuncs;
var
  W: TLineWalk;
  State: TWalkState;
  H: THeader;
  LineNo, I, NameAt, Open, Current: Integer;
  Nm: String;
  F: TOutlineFunc;
  Closes: TOutlineKind;

  procedure Keep;
  begin
    if Current >= 0 then
      Result[Current] := H.F;
    if H.Part = hpNone then
      Current := -1;
  end;

begin
  Result := nil;
  if ALines = nil then
    Exit;
  Open := 0;
  Current := -1;
  State := Default(TWalkState);
  H.BeginDefinition(Default(TOutlineFunc), hpNone);

  for LineNo := 1 to ALines.Count do
  begin
    WalkLine(W, ALines[LineNo - 1], State);
    if H.Part <> hpNone then
    begin
      H.BeginLine(W);
      Keep;
    end;

    while WalkNext(W) do
    begin
      if H.Part <> hpNone then
      begin
        if H.Take(W, LineNo) then
        begin
          Keep;
          Continue;
        end;
        Keep;
      end;
      if W.Token <> wtWord then
        Continue;

      { --- a terminator ------------------------------------------------- }
      if ((W.Word = 'endfunction') or (W.Word = 'endsub')) and (W.Depth = 0) then
      begin
        { CLOSES WHEREVER IT APPEARS AT DEPTH 0, and not only at a statement
          position. The depth is what says it is a terminator at all:
          `println max(1, endfunction)` compiles and runs -- the word is an
          ordinary variable there, because a terminator cannot be an argument.
          `function a() return 1 : end function` puts it after a complete
          statement, and the word can otherwise only be a function NAME -- which
          the header reader below has already eaten -- or a variable nobody
          writes. The walk has already merged `end function` into this one
          word, so both spellings arrive here the same. }
        if W.Word = 'endsub' then
          Closes := okSub
        else
          Closes := okFunction;
        for I := High(Result) downto 0 do
          if (Result[I].Kind <> okType) and (Result[I].EndLine = 0) then
          begin
            { The innermost, and only when it is the same kind: the rule the
              folder has. `endsub` in a function is a variable. }
            if Result[I].Kind = Closes then
            begin
              Result[I].EndLine := LineNo;
              Dec(Open);
            end;
            Break;
          end;
        Continue;
      end;

      { --- a definition ------------------------------------------------- }
      F := Default(TOutlineFunc);
      if WalkAtRoutine(W) then
      begin
        if W.Word = 'sub' then
          F.Kind := okSub;
      end
      else if WalkAtType(W) then
        F.Kind := okType
      else
        Continue;

      { THE NAME IS NOT A TOKEN THE WALK HAS AN OPINION ABOUT -- `function if(a)`
        is legal -- so it is read straight out of the line. }
      WalkSkipSpace(W);
      Nm := WalkTakeIdent(W, NameAt);
      if Nm = '' then
        Continue;
      F.Name := LowerCase(Nm);
      F.Display := Nm;
      F.Line := LineNo;
      F.HeadEnd := LineNo;
      F.Column := NameAt;
      if F.Kind = okType then
      begin
        { What a program writes is the maker. }
        F.Name := F.Name + '@';
        F.ParamCount := 0;
        W.InType := True;
        H.BeginDefinition(F, hpFields);
      end
      else
      begin
        F.ParamCount := -1;
        F.Nested := Open > 0;
        Inc(Open);
        H.BeginDefinition(F, hpName);
      end;
      Current := AddFunc(Result, F);
    end;

    if H.Part <> hpNone then
    begin
      H.EndLine(W);
      Keep;
    end;
    State := WalkEnd(W);
  end;

  { The buffer ended inside a parameter list. }
  if H.Part = hpParams then
  begin
    State := Default(TWalkState);
    WalkLine(W, '', State);
    H.BeginLine(W);
    Keep;
  end;
end;

function ScanIncludes(ALines: TStrings): TIncludeLines;
var
  W: TLineWalk;
  State: TWalkState;
  LineNo, I, N: Integer;
  Raw, Name: String;
begin
  Result := nil;
  if ALines = nil then
    Exit;
  State := Default(TWalkState);
  for LineNo := 1 to ALines.Count do
  begin
    WalkLine(W, ALines[LineNo - 1], State);
    while WalkNext(W) do
    begin
      if (W.Token = wtWord) and WalkAtType(W) then
        W.InType := True
      else if (W.Token = wtWord) and (W.Word = 'endtype') and (W.Depth = 0) then
        W.InType := False;
      if W.InType or (W.Token <> wtWord) or (W.Word <> 'include') or
         not (W.AtStatement and W.AtProgramLevel) then
        Continue;
      if not (WalkNext(W) and (W.Token = wtString)) then
        Continue;
      Raw := Copy(W.Line, W.Col + 1, W.Size - 1);
      if (Raw = '') or (Raw[Length(Raw)] <> '"') then
        Continue;                      // still being typed
      Name := '';
      I := 1;
      while I < Length(Raw) do
      begin
        if (Raw[I] = '\') or (Raw[I] = '"') then
          Inc(I);
        Name := Name + Raw[I];
        Inc(I);
      end;
      N := Length(Result);
      SetLength(Result, N + 1);
      Result[N].Name := Name;
      Result[N].Line := LineNo;
      Result[N].Column := W.Col;
      Result[N].Size := W.Size;
    end;
    State := WalkEnd(W);
  end;
end;

function ScanOutlineText(const AText: String): TOutlineFuncs;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    L.Text := AText;
    Result := ScanOutline(L);
  finally
    L.Free;
  end;
end;

{ ------------------------------------------------------------- the answers -- }

function OutlineRowText(const AFunc: TOutlineFunc): String;
begin
  if AFunc.ParamCount < 0 then
    Result := AFunc.Display
  else if AFunc.Kind = okType then
    Result := AFunc.Display + ' (' + AFunc.Params + ')'
  else
    Result := AFunc.Display + '(' + AFunc.Params + ')';
  case AFunc.Kind of
    okSub: Result := 'sub ' + Result;
    okType: Result := 'type ' + Result;
  end;
end;

function TakesArgs(const AFunc: TOutlineFunc; AArgCount: Integer): Boolean;
begin
  Result := (AArgCount < 0) or
    ((AArgCount >= AFunc.Required) and (AArgCount <= AFunc.ParamCount));
end;

function FuncSignature(const AFunc: TOutlineFunc; AArgIndex: Integer): String;
var
  I: Integer;
begin
  if AFunc.ParamCount < 0 then
    Exit('');
  Result := '';
  for I := 0 to High(AFunc.Items) do
  begin
    if I > 0 then
      Result := Result + ', ';
    if I = AArgIndex then
      Result := Result + '[' + AFunc.Items[I] + ']'
    else
      Result := Result + AFunc.Items[I];
  end;
  Result := '(' + Result + ')';
  if AFunc.Kind = okType then
    Result := '@' + Result;
  Result := AFunc.Display + Result;
end;

function FindOutlineFunc(const AFuncs: TOutlineFuncs; const AName: String;
  AArgCount: Integer): Integer;
var
  I: Integer;
  Want: String;
begin
  Result := -1;
  if AName = '' then
    Exit;
  Want := LowerCase(AName);
  for I := 0 to High(AFuncs) do
    if (AFuncs[I].Name = Want) and TakesArgs(AFuncs[I], AArgCount) then
      Exit(I);
end;

function CountOutlineFunc(const AFuncs: TOutlineFuncs; const AName: String): Integer;
var
  I: Integer;
  Want: String;
begin
  Result := 0;
  if AName = '' then
    Exit;
  Want := LowerCase(AName);
  for I := 0 to High(AFuncs) do
    if AFuncs[I].Name = Want then
      Inc(Result);
end;

function OutlineArities(const AFuncs: TOutlineFuncs; const AName: String): String;
var
  I: Integer;
  Want, Each: String;
  Seen: array of Integer;
  J, N: Integer;
  Known: Boolean;
begin
  Result := '';
  Seen := nil;
  Want := LowerCase(AName);
  for I := 0 to High(AFuncs) do
  begin
    if (AFuncs[I].Name <> Want) or (AFuncs[I].ParamCount < 0) then
      Continue;
    for N := AFuncs[I].Required to AFuncs[I].ParamCount do
    begin
      Known := False;
      for J := 0 to High(Seen) do
        if Seen[J] = N then
          Known := True;
      if Known then
        Continue;
      SetLength(Seen, Length(Seen) + 1);
      Seen[High(Seen)] := N;
      Each := IntToStr(N);
      if Result = '' then
        Result := Each
      else
        Result := Result + ', ' + Each;
    end;
  end;
  { `1, 2 or 3` rather than `1, 2, 3`, because this goes into a sentence. }
  I := LastDelimiter(',', Result);
  if I > 0 then
    Result := Copy(Result, 1, I - 1) + ' or' + Copy(Result, I + 1, MaxInt);
end;

function IsParamOrLocal(const AFunc: TOutlineFunc; const AName: String): Boolean;
begin
  { A field is no variable of the type's: `x` in a default is the program's. }
  Result := (AFunc.Kind <> okType) and
            NameListed(AFunc.Names + ',' + AFunc.Locals, AName);
end;

function NameListed(const AList, AName: String): Boolean;
var
  L: TStringList;
  I: Integer;
  Want: String;
begin
  Result := False;
  Want := LowerCase(Trim(AName));
  if Want = '' then
    Exit;
  L := TStringList.Create;
  try
    L.Delimiter := ',';
    L.StrictDelimiter := True;
    L.DelimitedText := AList;
    for I := 0 to L.Count - 1 do
      if LowerCase(Trim(L[I])) = Want then
        Exit(True);
  finally
    L.Free;
  end;
end;

function FuncAtLine(const AFuncs: TOutlineFuncs; ALine: Integer): Integer;
var
  I, Last: Integer;
begin
  Result := -1;
  for I := 0 to High(AFuncs) do
  begin
    if AFuncs[I].Line > ALine then
      Continue;
    Last := AFuncs[I].EndLine;
    { AN UNTERMINATED DEFINITION RUNS TO THE END, which is what it looks like on
      screen and what the compiler will say about it. }
    if Last = 0 then
      if AFuncs[I].Kind = okType then
        Last := AFuncs[I].Line
      else
        Last := MaxInt;
    if ALine <= Last then
      Result := I;         // the innermost wins: later entries overwrite
  end;
end;

function CallArgCount(const ALine: String; ANameEnd: Integer): Integer;
var
  W: TLineWalk;
begin
  Result := -1;
  if (ANameEnd < 1) or (ANameEnd > Length(ALine)) then
    Exit;
  WalkLine(W, ALine);
  W.At := ANameEnd;
  { A CALL IS AN IDENTIFIER WHOSE NEXT TOKEN IS `(`, and "token" is the word that
    matters: the lexer has already dropped the whitespace, so `f (7)` is a call
    and prints 70. Measured. The first version of this required the parenthesis
    to be the very next BYTE, which is a rule Phosphor does not have and which
    cost the arity of every call written with a space. }
  WalkSkipSpace(W);
  if (W.At > W.Len) or (W.Line[W.At] <> '(') then
    Exit;
  { AND THE COUNTING ITSELF IS THE WALK'S, which is the whole of item 18 in one
    line: a parameter list and an argument list are the same shape, they were
    read by two copies of one loop, and only one of the two had ever been told
    that `f(g(1, 2))` is one argument. }
  WalkTakeParens(W, Result);
end;

end.
