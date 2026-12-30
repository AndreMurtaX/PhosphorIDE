unit usynphosphor;

{ A SynEdit highlighter for Phosphor BASIC.

  WHAT A LINE NEEDS TO KNOW OF THE ONE BEFORE, AND WHAT IT DOES NOT. A SynEdit highlighter normally has to carry state
  across lines, because a block comment or a multi-line string opened on line 10
  changes how line 400 is coloured. Phosphor has neither: `'` and `rem` run to
  end of line and nothing else starts a comment, and a string literal that
  reaches a newline is the hard lexical error `unterminated string` rather than
  a continuation (engine/PhosphorLexer.pas#TLexer.Tokenize). So strings,
  comments and numbers are coloured by looking at one line alone. What does cross
  a line, since 2026-12-28, is an open bracket and an open `type`: a `next` in the
  middle of a call written over five lines is a variable. That is uphosphorfold's
  TWalkState, and it travels in the range with the fold stack.

  WHAT IT COLOURS THAT A KEYWORD LIST CANNOT. Two of Phosphor's rules are exactly
  the kind a beginner loses an hour to, and both are visible at lexing time, so
  they are painted as errors here rather than waited for:

    - AN UNKNOWN BACKSLASH ESCAPE. `"C:\temp"` is not a path, it is a tab; and
      `"\x"` is not a literal backslash-x, it is the compile error `unknown escape
      sequence`. The two offending characters get the error colour while the rest
      of the string stays a string, which is why a string can emit several tokens.
    - AN UNTERMINATED STRING. The whole run to end of line goes red.

  WHAT IT DELIBERATELY GETS WRONG. Phosphor's lexer has NO keyword table -- every
  keyword arrives at the parser as an ordinary identifier and is decided by
  POSITION (engine/PhosphorLexer.pas#TLexer.Tokenize). `next = 5` and `elseif += 3`
  are legal assignments. Colouring those words as keywords everywhere is therefore
  wrong in a way no highlighter can fix without being the parser. It is the right
  trade -- the alternative mis-colours every ordinary program to be correct about a
  rare one -- but it is a trade, and nothing downstream (folding, indentation) may
  be built on the assumption that a coloured keyword IS a keyword.

  The two words the LEXER itself owns, `rem` and `mod`, are the exception: those
  can never be variables, and this unit treats them as absolute.

  AND IT FOLDS NOW, WHICH COST SOMETHING THIS HEADER USED TO PROMISE.

  Until 2026-09-16 this class derived from TSynCustomHighlighter and had no range
  state at all, so editing line 10 never repainted line 400. Folding is not reachable without the other base class --
  TSynEditFoldedView refuses a highlighter that is not a TSynCustomFoldHighlighter
  (syneditfoldedview.pp:3570-3576) and there is no seam that accepts fold ranges
  from outside -- so the class was promoted, and a per-line fold stack is now
  carried whether or not anything is folded.

  WHAT THAT COSTS, MEASURED ON BOTH SIDES rather than argued about, 5000 lines:

                        before          after
    whole buffer        64.0 ms         see tests/phosphoridetest.lpr
    one line            0.0130 ms       (MeasureHighlighter prints all three
    an edit at the top  0.040 ms         on every run)

  The third number is the one that moves, and the first two cannot see it: the
  new cost is in PerformScan, which rescans forward until a line's range matches
  the stored one (synedithighlighter.pp:1752-1770). An edit inside a balanced
  block stops one line later; an edit that OPENS or CLOSES a block rescans to
  the end of the file.

  GetRange/SetRange/ResetRange stay the base class's.

  AND THE FOLD DECISIONS ARE NOT MADE HERE. They are `uphosphorfold`'s, computed
  structurally from the line's text -- not from what this unit painted. That is
  the roadmap's own instruction and the reason is the paragraph above about
  keywords by position: a fold built on the colouring would hide code in six
  legal programs, each of which that unit names and pins. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Graphics, SynEditHighlighter, SynEditHighlighterFoldBase,
  SynEditTypes, uphosphorlang, uphosphorfold;

type
  TPhosphorTokenKind = (
    ptkNull,          // past the end of the line
    ptkSpace,
    ptkComment,       // ' ... and rem ...
    ptkString,
    ptkNumber,
    ptkKeyword,       // if, while, print, ...
    ptkOperatorWord,  // and, or, not, mod
    ptkLiteral,       // true, false, null
    ptkBuiltinCore,   // always available
    ptkBuiltinPkg,    // only where the host links the package
    ptkBuiltinGui,    // only where a graphical session was reachable
    ptkLabelName,     // name: at the start of a line
    ptkIdentifier,
    ptkSymbol,
    ptkError          // unknown escape, unterminated string
  );

  { TSynPhosphorSyn }

  TSynPhosphorSyn = class(TSynCustomFoldHighlighter)
  private
    FLine: String;
    FLineLen: Integer;
    FRun: Integer;          // 1-based scan position
    FTokenPos: Integer;     // 1-based start of the current token
    FTokenKind: TPhosphorTokenKind;
    FInString: Boolean;     // mid-literal, between two emitted pieces
    FFirstOnLine: Boolean;  // no code token emitted on this line yet
    { The two code tokens before this one, folded, '' for anything but a word. They
      are how `each` and `in` are told from variables of those names. }
    FBefore, FBefore2: String;

    { What this line does to the block structure, decided once in SetLine by
      uphosphorfold and then drained in Next at the token each event names. The
      event carries a real column, so a fold node gets real bounds instead of a
      zero-width point at the end of the line. }
    FFoldEvents: TFoldEvents;
    FFoldNext: Integer;
    { The length of the word whose event is being given to SynEdit, 0 at any other time. }
    FFoldLen: Integer;

    FCommentAttri: TSynHighlighterAttributes;
    FStringAttri: TSynHighlighterAttributes;
    FNumberAttri: TSynHighlighterAttributes;
    FKeywordAttri: TSynHighlighterAttributes;
    FOperatorWordAttri: TSynHighlighterAttributes;
    FLiteralAttri: TSynHighlighterAttributes;
    FBuiltinAttri: TSynHighlighterAttributes;
    FPackageAttri: TSynHighlighterAttributes;
    FGuiAttri: TSynHighlighterAttributes;
    FLabelAttri: TSynHighlighterAttributes;
    FIdentifierAttri: TSynHighlighterAttributes;
    FSymbolAttri: TSynHighlighterAttributes;
    FSpaceAttri: TSynHighlighterAttributes;
    FErrorAttri: TSynHighlighterAttributes;

    procedure ScanSpace;
    procedure ScanComment;
    procedure ScanNumber;
    procedure ScanIdentifier;
    procedure ScanString;
    procedure ScanSymbol;
    function LooksLikeLabel: Boolean;
    function InItsPlace(const AWord: String): Boolean;
    procedure DrainFoldEvents;
    function TopPhosphorBlock: TPhosphorBlock;
  protected
    function GetIdentChars: TSynIdentChars; override;
    function GetSampleSource: String; override;

    { The four SynEdit asks of a fold highlighter, and only four: GetRange,
      SetRange and ResetRange are the base class's untouched. They shuttle the
      fold stack and RangeType, where SetLine keeps the state of the walk. }
    procedure CreateRootCodeFoldBlock; override;
    { And how wide the word of a fold is, for the box around it. }
    procedure GetTokenBounds(out LogX1, LogX2: Integer); override;
    function GetFoldConfigCount: Integer; override;
    function GetFoldConfigInternalCount: Integer; override;
    function GetFoldConfigInstance(Index: Integer): TSynCustomFoldConfig; override;
    function CreateFoldConfigInstance(Index: Integer): TSynCustomFoldConfig; override;
  public
    constructor Create(AOwner: TComponent); override;

    class function GetLanguageName: String; override;

    procedure SetLine(const NewValue: String; LineNumber: Integer); override;
    procedure Next; override;
    function GetEol: Boolean; override;
    function GetToken: String; override;
    procedure GetTokenEx(out TokenStart: PChar; out TokenLength: Integer); override;
    function GetTokenAttribute: TSynHighlighterAttributes; override;
    function GetTokenKind: Integer; override;
    function GetTokenPos: Integer; override;
    function GetDefaultAttribute(Index: Integer): TSynHighlighterAttributes; override;

    { Repaint-safe colour swap. Both themes are defined here rather than in the
      form, so that a second window, a print preview or a future embedded viewer
      gets the same colours without copying a table. }
    procedure ApplyTheme(ADark: Boolean);
  published
    property CommentAttri: TSynHighlighterAttributes read FCommentAttri write FCommentAttri;
    property StringAttri: TSynHighlighterAttributes read FStringAttri write FStringAttri;
    property NumberAttri: TSynHighlighterAttributes read FNumberAttri write FNumberAttri;
    property KeywordAttri: TSynHighlighterAttributes read FKeywordAttri write FKeywordAttri;
    property OperatorWordAttri: TSynHighlighterAttributes read FOperatorWordAttri write FOperatorWordAttri;
    property LiteralAttri: TSynHighlighterAttributes read FLiteralAttri write FLiteralAttri;
    property BuiltinAttri: TSynHighlighterAttributes read FBuiltinAttri write FBuiltinAttri;
    property PackageAttri: TSynHighlighterAttributes read FPackageAttri write FPackageAttri;
    property GuiAttri: TSynHighlighterAttributes read FGuiAttri write FGuiAttri;
    property LabelAttri: TSynHighlighterAttributes read FLabelAttri write FLabelAttri;
    property IdentifierAttri: TSynHighlighterAttributes read FIdentifierAttri write FIdentifierAttri;
    property SymbolAttri: TSynHighlighterAttributes read FSymbolAttri write FSymbolAttri;
    property SpaceAttri: TSynHighlighterAttributes read FSpaceAttri write FSpaceAttri;
    property ErrorAttri: TSynHighlighterAttributes read FErrorAttri write FErrorAttri;
  end;

implementation

const
  { The complete escape set (engine/PhosphorLexer.pas#TLexer.Tokenize). Anything
    else after a backslash is a compile error, which is what ptkError paints. }
  ValidEscapes = ['n', 't', 'r', '0', 'a', 'b', 'f', 'v', '\', '"'];

  IdentStart = ['A'..'Z', 'a'..'z', '_'];
  IdentChar = ['A'..'Z', 'a'..'z', '0'..'9', '_'];
  { A type suffix is PART of the name -- `left$` is one token, never `left` then a
    symbol (engine/PhosphorLexer.pas#TLexer.Tokenize). }
  SuffixChar = ['$', '%', '@', '?'];
  DigitChar = ['0'..'9'];

constructor TSynPhosphorSyn.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);

  FCommentAttri := TSynHighlighterAttributes.Create('Comment', 'Comment');
  AddAttribute(FCommentAttri);
  FStringAttri := TSynHighlighterAttributes.Create('String', 'String');
  AddAttribute(FStringAttri);
  FNumberAttri := TSynHighlighterAttributes.Create('Number', 'Number');
  AddAttribute(FNumberAttri);
  FKeywordAttri := TSynHighlighterAttributes.Create('Keyword', 'Keyword');
  AddAttribute(FKeywordAttri);
  FOperatorWordAttri := TSynHighlighterAttributes.Create('Word operator', 'WordOperator');
  AddAttribute(FOperatorWordAttri);
  FLiteralAttri := TSynHighlighterAttributes.Create('Literal', 'Literal');
  AddAttribute(FLiteralAttri);
  FBuiltinAttri := TSynHighlighterAttributes.Create('Built-in function', 'Builtin');
  AddAttribute(FBuiltinAttri);
  FPackageAttri := TSynHighlighterAttributes.Create('Package function', 'PackageFunc');
  AddAttribute(FPackageAttri);
  FGuiAttri := TSynHighlighterAttributes.Create('GUI function', 'GuiFunc');
  AddAttribute(FGuiAttri);
  FLabelAttri := TSynHighlighterAttributes.Create('Label', 'Label');
  AddAttribute(FLabelAttri);
  FIdentifierAttri := TSynHighlighterAttributes.Create('Identifier', 'Identifier');
  AddAttribute(FIdentifierAttri);
  FSymbolAttri := TSynHighlighterAttributes.Create('Symbol', 'Symbol');
  AddAttribute(FSymbolAttri);
  FSpaceAttri := TSynHighlighterAttributes.Create('Space', 'Space');
  AddAttribute(FSpaceAttri);
  FErrorAttri := TSynHighlighterAttributes.Create('Lexical error', 'Error');
  AddAttribute(FErrorAttri);

  ApplyTheme(False);
  SetAttributesOnChange(@DefHighlightChange);
end;

class function TSynPhosphorSyn.GetLanguageName: String;
begin
  Result := 'Phosphor BASIC';
end;

function TSynPhosphorSyn.GetIdentChars: TSynIdentChars;
begin
  { Includes the suffixes, so that double-clicking `count%` selects the whole name
    and a word-boundary search for `left$` behaves. }
  Result := IdentChar + SuffixChar;
end;

function TSynPhosphorSyn.GetSampleSource: String;
begin
  Result :=
    '''' + ' a greeting, and the traps this editor paints' + LineEnding +
    'const GREETING = "hello"' + LineEnding +
    'name$ = "world"' + LineEnding +
    'count% = 3' + LineEnding +
    LineEnding +
    'for i = 1 to count%' + LineEnding +
    '  println GREETING + ", " + ucase$(name$)' + LineEnding +
    'next' + LineEnding +
    LineEnding +
    'if count% > 2 and true = true then' + LineEnding +
    '  println "path: C:\\temp"      ' + '''' + ' doubled, because \t is a tab' + LineEnding +
    'endif' + LineEnding;
end;

procedure TSynPhosphorSyn.ApplyTheme(ADark: Boolean);
begin
  BeginUpdate;
  try
    if ADark then
    begin
      FCommentAttri.Foreground := $989898;
      FCommentAttri.Style := [fsItalic];
      FStringAttri.Foreground := $7CD68A;
      FNumberAttri.Foreground := $B5CEA8;
      FKeywordAttri.Foreground := $D69C56;
      FKeywordAttri.Style := [fsBold];
      FOperatorWordAttri.Foreground := $D69C56;
      FLiteralAttri.Foreground := $D69C56;
      FBuiltinAttri.Foreground := $DCDCAA;
      FPackageAttri.Foreground := $C586C0;
      FGuiAttri.Foreground := $D7BA7D;
      FLabelAttri.Foreground := $9CDCFE;
      FLabelAttri.Style := [fsBold];
      FIdentifierAttri.Foreground := clNone;
      FSymbolAttri.Foreground := $B4B4B4;
      FSpaceAttri.Background := clNone;
      FErrorAttri.Foreground := $5555FF;
      FErrorAttri.Style := [fsUnderline];
    end
    else
    begin
      FCommentAttri.Foreground := clGreen;
      FCommentAttri.Style := [fsItalic];
      FStringAttri.Foreground := clMaroon;
      FNumberAttri.Foreground := clNavy;
      FKeywordAttri.Foreground := clNavy;
      FKeywordAttri.Style := [fsBold];
      FOperatorWordAttri.Foreground := clNavy;
      FLiteralAttri.Foreground := clNavy;
      FBuiltinAttri.Foreground := clTeal;
      FPackageAttri.Foreground := clPurple;
      FGuiAttri.Foreground := clOlive;
      FLabelAttri.Foreground := clBlue;
      FLabelAttri.Style := [fsBold];
      FIdentifierAttri.Foreground := clNone;
      FSymbolAttri.Foreground := clBlack;
      FSpaceAttri.Background := clNone;
      FErrorAttri.Foreground := clRed;
      FErrorAttri.Style := [fsUnderline];
    end;
  finally
    EndUpdate;
  end;
end;

{ ------------------------------------------------------------------ scanning - }

{ TWalkState in a pointer, which is what a range carries. nil is all zeros, and it
  is what a range begins as. }
function PackState(const AState: TWalkState): Pointer;
begin
  Result := Pointer(PtrUInt(AState.Depth) * 4 + PtrUInt(Ord(AState.IfWaits)) * 2 +
                    PtrUInt(Ord(AState.InType)));
end;

function UnpackState(APacked: Pointer): TWalkState;
begin
  Result.Depth := PtrUInt(APacked) div 4;
  Result.IfWaits := (PtrUInt(APacked) and 2) <> 0;
  Result.InType := (PtrUInt(APacked) and 1) <> 0;
end;

procedure TSynPhosphorSyn.SetLine(const NewValue: String; LineNumber: Integer);
var
  State: TWalkState;
begin
  inherited SetLine(NewValue, LineNumber);
  FLine := NewValue;
  FLineLen := Length(FLine);
  FRun := 1;
  FInString := False;
  FFirstOnLine := True;
  FBefore := '';
  FBefore2 := '';
  { ONCE PER LINE, BEFORE ANY TOKEN. The decisions need the whole line -- an
    `if` opens a block only when nothing follows its `then`, and a block that
    opens and closes here folds nothing -- so they cannot be made token by
    token. See uphosphorfold's header for the six legal programs that proved it. }
  State := UnpackState(CodeFoldRange.RangeType);
  FFoldEvents := ScanFoldLine(NewValue, State);
  { AND WHAT THE LINE LEAVES FOR THE NEXT ONE goes in the range SynEdit keeps for
    each line, beside the fold stack. Its Compare reads RangeType, so a bracket
    that opens or closes makes the lines below be scanned again, and one that
    changes nothing stops the rescan where it always stopped. }
  CodeFoldRange.RangeType := PackState(State);
  FFoldNext := 0;
  Next;
end;

function TSynPhosphorSyn.TopPhosphorBlock: TPhosphorBlock;
begin
  Result := TPhosphorBlock(PtrUInt(TopCodeFoldBlockType));
end;

procedure TSynPhosphorSyn.DrainFoldEvents;
begin
  { Every event whose word BEGINS at the token just scanned. The node that the base
    class builds from GetTokenBounds takes the length of the event, because
    `end while` is one word to Phosphor and two tokens here. }
  while (FFoldNext <= High(FFoldEvents)) and
        (FFoldEvents[FFoldNext].Col = FTokenPos) do
  begin
    FFoldLen := FFoldEvents[FFoldNext].Len;
    if FFoldEvents[FFoldNext].Kind = feOpen then
      StartCodeFoldBlock(Pointer(PtrInt(Ord(FFoldEvents[FFoldNext].Block))))
    else
      { ONLY WHEN IT IS THE BLOCK THAT IS ACTUALLY OPEN. EndCodeFoldBlock pops
        whatever is on top (synedithighlighterfoldbase.pas:2155-2165), so an
        unmatched terminator -- a `next` at top level, an `endif` in a file
        somebody is still writing -- would pop somebody else's block and every
        fold below it would be wrong. }
      if TopPhosphorBlock = FFoldEvents[FFoldNext].Block then
        EndCodeFoldBlock;
    Inc(FFoldNext);
  end;
  FFoldLen := 0;
end;

{ Until 2026-12-30 the token was the answer, and the box around the end of a block held
  the `end` of `end while` and nothing more. }
procedure TSynPhosphorSyn.GetTokenBounds(out LogX1, LogX2: Integer);
begin
  inherited GetTokenBounds(LogX1, LogX2);
  if FFoldLen > 0 then
    LogX2 := LogX1 + FFoldLen;
end;

procedure TSynPhosphorSyn.ScanSpace;
begin
  while (FRun <= FLineLen) and (FLine[FRun] in [#1..#32]) do
    Inc(FRun);
  FTokenKind := ptkSpace;
end;

procedure TSynPhosphorSyn.ScanComment;
begin
  FRun := FLineLen + 1;
  FTokenKind := ptkComment;
end;

procedure TSynPhosphorSyn.ScanNumber;
begin
  { [0-9]+ ( . [0-9]+ )? ( [eE] [+-]? [0-9]+ )?  -- and every optional part is
    taken only when the digits that justify it are actually there, so `1.` is the
    number 1 followed by a stray dot, exactly as the lexer sees it
    (engine/PhosphorLexer.pas#TLexer.Tokenize). }
  while (FRun <= FLineLen) and (FLine[FRun] in DigitChar) do
    Inc(FRun);

  if (FRun < FLineLen) and (FLine[FRun] = '.') and (FLine[FRun + 1] in DigitChar) then
  begin
    Inc(FRun);
    while (FRun <= FLineLen) and (FLine[FRun] in DigitChar) do
      Inc(FRun);
  end;

  if (FRun <= FLineLen) and (FLine[FRun] in ['e', 'E']) then
  begin
    if (FRun < FLineLen) and (FLine[FRun + 1] in DigitChar) then
      Inc(FRun, 2)
    else if (FRun + 2 <= FLineLen) and (FLine[FRun + 1] in ['+', '-']) and
            (FLine[FRun + 2] in DigitChar) then
      Inc(FRun, 3)
    else
    begin
      FTokenKind := ptkNumber;
      Exit;
    end;
    while (FRun <= FLineLen) and (FLine[FRun] in DigitChar) do
      Inc(FRun);
  end;

  FTokenKind := ptkNumber;
end;

function TSynPhosphorSyn.LooksLikeLabel: Boolean;
var
  I: Integer;
begin
  { `name:` at the start of a line. An approximation of the compiler's rule,
    which also requires top level and excludes the reserved words -- the
    reserved-word half is checked by the caller, the top-level half cannot be
    known from one line. A label written inside a block is REFUSED by the compiler
    (engine/PhosphorCompiler.pas#TPhosphorCompiler.ParseStatementBody), so painting
    one marks a line the compile will stop at. (This said 'a no-op' until 2026-10-05.) }
  Result := False;
  if not FFirstOnLine then
    Exit;
  I := FRun;
  while (I <= FLineLen) and (FLine[I] in [#1..#32]) do
    Inc(I);
  Result := (I <= FLineLen) and (FLine[I] = ':');
end;

{ `sub`, `type`, `each`, `in` and `include` are words only in one place each, and
  names everywhere else (engine/PhosphorCompiler.pas#TPhosphorCompiler.TypeAhead,
  and ParseStatementBody beside it). Unlike `next`, they are names people really
  give -- `type = 3` -- so they are coloured by where they stand. }
function TSynPhosphorSyn.InItsPlace(const AWord: String): Boolean;
var
  I, Start: Integer;
  After: String;
begin
  if AWord = 'each' then
    Exit(FBefore = 'for');
  if AWord = 'in' then
    Exit(FBefore2 = 'each');
  if (AWord <> 'sub') and (AWord <> 'type') and (AWord <> 'include') then
    Exit(True);
  if FBefore = 'end' then
    Exit(AWord <> 'include');
  I := FRun;
  while (I <= FLineLen) and (FLine[I] in [#1..#32]) do
    Inc(I);
  if I > FLineLen then
    Exit(False);
  if AWord = 'include' then
    Exit(FLine[I] = '"');
  if not (FLine[I] in IdentStart) then
    Exit(False);
  Start := I;
  while (I <= FLineLen) and (FLine[I] in IdentChar) do
    Inc(I);
  After := LowerCase(Copy(FLine, Start, I - Start));
  Result := (After <> 'and') and (After <> 'or') and (After <> 'mod');
end;

procedure TSynPhosphorSyn.ScanIdentifier;
var
  Word: String;
  Kind: TPhosphorWordKind;
begin
  Inc(FRun);
  while (FRun <= FLineLen) and (FLine[FRun] in IdentChar) do
    Inc(FRun);
  if (FRun <= FLineLen) and (FLine[FRun] in SuffixChar) then
    Inc(FRun);

  Word := LowerCase(Copy(FLine, FTokenPos, FRun - FTokenPos));

  { WHAT FOLLOWS A DOT IS A FIELD, whatever else the word is: `n@.next`. }
  if (FTokenPos > 1) and (FLine[FTokenPos - 1] = '.') then
  begin
    FTokenKind := ptkIdentifier;
    Exit;
  end;

  { `rem` is not a word the parser decides about: the LEXER swallows the rest of
    the line the moment it sees it, so `rem` is a comment and `remark` is not
    (engine/PhosphorLexer.pas#TLexer.Tokenize). }
  if Word = 'rem' then
  begin
    FRun := FLineLen + 1;
    FTokenKind := ptkComment;
    Exit;
  end;

  { ONE SEARCH, NOT SIX. This was a chain of four calls over SIX sorted indexes,
    asked in turn -- the fourth call, PhosphorBuiltinTier, looped over one index
    per tier -- so a word in none of them, which is what a person's own names are
    and therefore most words in most programs, paid for all six before being told
    no. Measured at -O3 on 2026-09-17: 3,5 us for that miss against 0,04 us for
    the LowerCase(Copy(...)) just above. Two identifiers on a line is about 7 us,
    and it is paid on every line of every rescan, every file open and every
    scroll, not only on the cascading keystroke roadmap item 19 was about.

    The ORDER of the old chain is preserved where it mattered: `error` is both a
    keyword and a core built-in, the chain asked keywords first, and the
    generator's merge keeps that -- see PhosphorClassify. }
  if PhosphorClassify(Word, Kind) and
     ((Kind <> pwkKeyword) or InItsPlace(Word)) then
    case Kind of
      pwkOperator: FTokenKind := ptkOperatorWord;
      pwkLiteral: FTokenKind := ptkLiteral;
      pwkKeyword: FTokenKind := ptkKeyword;
      pwkBuiltinCore: FTokenKind := ptkBuiltinCore;
      pwkBuiltinPackage: FTokenKind := ptkBuiltinPkg;
    else
      FTokenKind := ptkBuiltinGui;
    end
  else if LooksLikeLabel then
    FTokenKind := ptkLabelName
  else
    FTokenKind := ptkIdentifier;
end;

procedure TSynPhosphorSyn.ScanString;
var
  C: Char;
begin
  { A literal can come back as SEVERAL tokens, so that a bad escape inside an
    otherwise fine string is the only thing painted red. FInString says whether
    this call is opening the literal or resuming it. }
  if not FInString then
  begin
    Inc(FRun);          // the opening quote
    FInString := True;
  end;

  while FRun <= FLineLen do
  begin
    C := FLine[FRun];

    if C = '"' then
    begin
      if (FRun < FLineLen) and (FLine[FRun + 1] = '"') then
      begin
        Inc(FRun, 2);   // "" is one quote and does NOT close the literal
        Continue;
      end;
      Inc(FRun);
      FInString := False;
      FTokenKind := ptkString;
      Exit;
    end;

    if C = '\' then
    begin
      if FRun = FLineLen then
      begin
        { A backslash as the last byte of the line: the literal cannot close. }
        Inc(FRun);
        FInString := False;
        FTokenKind := ptkError;
        Exit;
      end;
      if FLine[FRun + 1] in ValidEscapes then
      begin
        Inc(FRun, 2);
        Continue;
      end;
      { An unknown escape. Emit whatever string came before it first, then this
        call's successor emits the two offending characters on their own. }
      if FRun > FTokenPos then
      begin
        FTokenKind := ptkString;
        Exit;
      end;
      Inc(FRun, 2);
      FTokenKind := ptkError;
      Exit;
    end;

    Inc(FRun);
  end;

  { Ran off the end of the line with the literal still open. In Phosphor that is
    not a continuation, it is the error `unterminated string`. }
  FInString := False;
  FTokenKind := ptkError;
end;

procedure TSynPhosphorSyn.ScanSymbol;
var
  C, D: Char;
begin
  C := FLine[FRun];
  Inc(FRun);

  { The compound assignments are two ADJACENT characters -- `x + = 1` is not one
    (docs/language-reference.md:139-140) -- and `<=`, `>=`, `<>` likewise. }
  if FRun <= FLineLen then
  begin
    D := FLine[FRun];
    if ((C in ['+', '-', '*', '/']) and (D = '=')) or
       ((C = '<') and (D in ['=', '>'])) or
       ((C = '>') and (D = '=')) then
      Inc(FRun);
  end;

  FTokenKind := ptkSymbol;
end;

procedure TSynPhosphorSyn.Next;
var
  C: Char;
begin
  FTokenPos := FRun;

  if FRun > FLineLen then
  begin
    FTokenKind := ptkNull;
    Exit;
  end;

  if FInString then
  begin
    ScanString;
    Exit;
  end;

  C := FLine[FRun];

  if C in [#1..#32] then
  begin
    ScanSpace;
    Exit;
  end;

  { Everything below is a code token, so the "first thing on this line" window --
    which is all that makes a label a label -- closes after it. }
  try
    if C = '''' then
    begin
      ScanComment;
      Exit;
    end;
    if C = '"' then
    begin
      ScanString;
      Exit;
    end;
    if C in DigitChar then
    begin
      ScanNumber;
      Exit;
    end;
    if C in IdentStart then
    begin
      ScanIdentifier;
      Exit;
    end;
    ScanSymbol;
  finally
    FFirstOnLine := False;
    FBefore2 := FBefore;
    FBefore := '';
    if C in IdentStart then
      FBefore := LowerCase(Copy(FLine, FTokenPos, FRun - FTokenPos));
    DrainFoldEvents;
  end;
end;

{ ---------------------------------------------------------------- folding -- }

procedure TSynPhosphorSyn.CreateRootCodeFoldBlock;
begin
  inherited CreateRootCodeFoldBlock;
  { The type TopCodeFoldBlockType answers when nothing is open. It has to be a
    value no real block uses, which is why pbNone is last in the enum. }
  RootCodeFoldBlock.InitRootBlockType(Pointer(PtrInt(Ord(pbNone))));
end;

function TSynPhosphorSyn.GetFoldConfigCount: Integer;
begin
  { The CONFIGURABLE prefix: the nine real kinds, without pbNone. }
  Result := Ord(pbNone);
end;

function TSynPhosphorSyn.GetFoldConfigInternalCount: Integer;
begin
  { Every value, pbNone included -- this is what sizes the array. }
  Result := Ord(pbNone) + 1;
end;

function TSynPhosphorSyn.GetFoldConfigInstance(Index: Integer): TSynCustomFoldConfig;
begin
  Result := inherited GetFoldConfigInstance(Index);
  { THE BASE CLASS SETS THIS FALSE, and a fold highlighter that does not turn it
    on compiles, scans, balances its stack and folds absolutely nothing -- with
    no error anywhere (synedithighlighterfoldbase.pas:2030-2035). }
  Result.Enabled := True;
  { AND fmMarkup IS WHAT PAINTS THE OTHER END OF A BLOCK -- see
    CreateFoldConfigInstance, which is where the mode is allowed at all. }
  Result.Modes := [fmFold, fmMarkup];
end;

function TSynPhosphorSyn.CreateFoldConfigInstance(Index: Integer): TSynCustomFoldConfig;
begin
  { fmMarkup IS HALF OF ROADMAP ITEM 22, AND IT COSTS THIS LINE.

    SynEdit already creates a TSynEditMarkupWordGroup for every editor and hands
    it whatever highlighter the editor is given (synedit.pp:2367, :6790). That
    markup finds the partner of the word under the caret through the fold NODE
    INFO the base class emits, and paints both -- but it filters on nodes
    carrying `sfaMarkup`, and that action comes from the fold config's Modes:
    `if fmMarkup in AValue then FFoldActions := FFoldActions + [sfaMarkup]`
    (synedithighlighterfoldbase.pas:2660).

    THE DEFAULT IS [fmFold] ALONE, and Modes is filtered through SupportedModes
    on the way in (:2654), so asking for fmMarkup without widening the supported
    set does nothing at all. Measured before this existed: with the caret inside
    `function` on line 6 of tools/lane/folding.bas, neither it nor its
    `end function` was painted.

    The two-argument constructor is how the supported set is chosen -- the
    property setter for it is deprecated in favour of exactly this.

    NOTHING ELSE IS ASKED FOR. fmHide would let a block swallow its own header
    row, which roadmap item 20 depends on not happening; fmOutline draws a
    vertical guide down a gutter column this editor does not have. }
  Result := TSynCustomFoldConfig.Create([fmFold, fmMarkup], True);
end;

{ ------------------------------------------------------------ SynEdit's asks - }

function TSynPhosphorSyn.GetEol: Boolean;
begin
  Result := FTokenKind = ptkNull;
end;

function TSynPhosphorSyn.GetToken: String;
begin
  Result := Copy(FLine, FTokenPos, FRun - FTokenPos);
end;

procedure TSynPhosphorSyn.GetTokenEx(out TokenStart: PChar; out TokenLength: Integer);
begin
  TokenLength := FRun - FTokenPos;
  if TokenLength > 0 then
    TokenStart := @FLine[FTokenPos]
  else
    TokenStart := nil;
end;

function TSynPhosphorSyn.GetTokenPos: Integer;
begin
  { SynEdit wants this 0-based; the scanner works 1-based against a String. }
  Result := FTokenPos - 1;
end;

function TSynPhosphorSyn.GetTokenKind: Integer;
begin
  Result := Ord(FTokenKind);
end;

function TSynPhosphorSyn.GetTokenAttribute: TSynHighlighterAttributes;
begin
  case FTokenKind of
    ptkComment: Result := FCommentAttri;
    ptkString: Result := FStringAttri;
    ptkNumber: Result := FNumberAttri;
    ptkKeyword: Result := FKeywordAttri;
    ptkOperatorWord: Result := FOperatorWordAttri;
    ptkLiteral: Result := FLiteralAttri;
    ptkBuiltinCore: Result := FBuiltinAttri;
    ptkBuiltinPkg: Result := FPackageAttri;
    ptkBuiltinGui: Result := FGuiAttri;
    ptkLabelName: Result := FLabelAttri;
    ptkIdentifier: Result := FIdentifierAttri;
    ptkSymbol: Result := FSymbolAttri;
    ptkError: Result := FErrorAttri;
    ptkSpace: Result := FSpaceAttri;
  else
    Result := nil;
  end;
end;

function TSynPhosphorSyn.GetDefaultAttribute(Index: Integer): TSynHighlighterAttributes;
begin
  case Index of
    SYN_ATTR_COMMENT: Result := FCommentAttri;
    SYN_ATTR_IDENTIFIER: Result := FIdentifierAttri;
    SYN_ATTR_KEYWORD: Result := FKeywordAttri;
    SYN_ATTR_STRING: Result := FStringAttri;
    SYN_ATTR_WHITESPACE: Result := FSpaceAttri;
    SYN_ATTR_SYMBOL: Result := FSymbolAttri;
  else
    Result := nil;
  end;
end;

end.
