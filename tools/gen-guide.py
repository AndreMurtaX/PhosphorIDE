#!/usr/bin/env python3
"""Write src/ai/uaiguide.pas: what the assistant knows of Phosphor.

A model has never seen this language, or has seen an older one. What it is told comes
from Phosphor's own pages, by this script, for the reason tools/gen-keywords.py gives:
a fact about the other repository is extracted and never retyped.

    python tools/gen-guide.py ../Phosphor            # rewrite the unit
    python tools/gen-guide.py ../Phosphor --check    # fail if it would change

THE GUIDE goes before every conversation: the sections of the language reference in
SECTIONS, every built-in as its page writes it, and three whole programs. It is paid for
in each request, so it has limits, MOST_GUIDE and MOST_NAMES, and the script refuses to
pass them. THE PAGES are every library page and every section of the reference: they are
sent only when the model calls look_up.

What is taken out of both: when a thing changed, which is of no use to who writes a new
program; links; and what an example prints. A block of code that is notation and not a
program is marked as text, so that every ```basic of the guide compiles. phosphorcontract
compiles them all.
"""

import importlib.util
import os
import re
import sys

MOST_GUIDE = 40000
MOST_NAMES = 40000

# (heading, how much of it): a number of blocks from the start, or None for all. A block
# is a paragraph, a list, a table or a program.
SECTIONS = [
    ('Quick reference', None),
    ('Tips & common mistakes', None),
    ('Program structure & comments', None),
    ('Data types & the suffix convention', 4),
    ('Variables & CONST', 2),
    ('Operators', 3),
    ('IF / ELSEIF / ELSE', 4),
    ('Loops', None),
    ('SELECT CASE', None),
    ('Functions & LOCAL', None),
    ('Default values', 3),
    ('LOCAL with a value', 3),
    ('SUB: a function that answers nothing', 2),
    ('Arrays', None),
    ('Records: TYPE', None),
    ('Strings', None),
    ('Output', 2),
    ('PRINT USING', 2),
    ('Console input', 2),
    ('DATA / READ / RESTORE', 2),
    ('Files', 6),
    ('Several files: INCLUDE', None),
    ('Error handling (errors are values)', 1),
]
EXAMPLES = ['inventory.bas', 'gui_demo.bas', 'cave.bas']


def fail(what):
    sys.exit('gen-guide: ' + what)


def read(path):
    with open(path, encoding='utf-8-sig') as f:
        return f.read().replace('\r\n', '\n')


def blocks_of(text):
    """Paragraphs, lists, tables and fenced code, each whole."""
    out, cur, fence = [], [], False
    for line in text.split('\n'):
        if line.startswith('```'):
            if not fence and cur:
                out.append('\n'.join(cur))
                cur = []
            cur.append(line)
            if fence:
                out.append('\n'.join(cur))
                cur = []
            fence = not fence
        elif fence or line.strip():
            cur.append(line)
        elif cur:
            out.append('\n'.join(cur))
            cur = []
    if fence:
        fail('a fence that nothing closes')
    if cur:
        out.append('\n'.join(cur))
    return out


def clean(text):
    """The blocks of a section, without history, links and outputs."""
    out = []
    for b in blocks_of(text):
        if b.startswith('```'):
            head, body = b.split('\n', 1)
            if head == '```':
                # What the program above prints. A grammar has no program above it.
                if out and out[-1].startswith('```basic'):
                    continue
                head = '```text'
            elif head != '```basic':
                head = '```text'
            out.append(head + '\n' + body)
            continue
        if re.fullmatch(r'-{3,}', b.strip()):
            continue
        b = re.sub(r'\*\((?:[^()]|\([^()]*\))*?\b[Ss]ince\s+\d{4}-\d\d-\d\d(?:[^()]|\([^()]*\))*?\)\*', '', b)
        b = re.sub(r',? and until \d{4}-\d\d-\d\d[^.]*(?=\.)', '', b)
        b = re.sub(r'\s*\(Until \d{4}-\d\d-\d\d(?:[^()]|\([^()]*\))*\)', '', b)
        # To the end of the paragraph, or of the item of a list.
        b = re.sub(r'\s*\bUntil \d{4}-\d\d-\d\d.*?(?=\n- |\n\d+\. |\n\||\Z)', '', b, flags=re.S)
        b = re.sub(r'!\[[^\]]*\]\([^)]*\)', '', b)
        b = re.sub(r'\[([^\[\]]+)\]\((?:[^()\s]+)\)', r'\1', b)
        b = re.sub(r'<[^>\n]*(?:name|id)="[^>\n]*>|</a>', '', b)
        b = re.sub(r'\s+:(?= )', ':', b) if '|' not in b else b
        b = '\n'.join(x.rstrip() for x in b.split('\n') if x.strip())
        if b.strip():
            out.append(b)
    return out


def sections_of(text):
    """[(heading, text up to the next heading of any level)], outside of the fences."""
    out, name, cur, fence = [], None, [], False
    for line in text.split('\n'):
        if line.startswith('```'):
            fence = not fence
        m = None if fence else re.match(r'#{1,4} (.*)', line)
        if m:
            if name is not None:
                out.append((name, '\n'.join(cur)))
            name, cur = m.group(1).strip().replace('`', ''), []
        else:
            cur.append(line)
    out.append((name, '\n'.join(cur)))
    return out


def builtins_of(phosphor):
    """Every name and its signatures, by the script that owns the question."""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'gen-keywords.py')
    spec = importlib.util.spec_from_file_location('gen_keywords', path)
    words = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(words)
    tiers, sigs = words.collect(phosphor)[:2]
    names = set()
    for tier in tiers.values():
        names |= set(tier)
    return names, sigs


def calls_in(page, names):
    """The built-ins of the tables of a page, as it writes them: name(arguments)."""
    out = []
    for line in page.split('\n'):
        if not line.startswith('|'):
            continue
        cell = re.split(r'(?<!\\)\|', line)[1]
        for m in re.finditer(r'([a-z_][a-z0-9_]*[$%@?]?)(\((?:[^()]|\([^()]*\))*\))', cell, re.I):
            if m.group(1).lower() in names and m.group(0) not in out:
                out.append(m.group(0))
    return out


PLAIN = {'\u2014': '-', '\u2013': '-', '\u2192': '->', '\u2026': '...', '\u2018': "'",
         '\u2019': "'", '\u201c': '"', '\u201d': '"', '\u00a0': ' ', '\u2212': '-'}


def pascal(line):
    """One line as a constant: ASCII between quotes, and the bytes of the rest."""
    for a, b in PLAIN.items():
        line = line.replace(a, b)
    out, run = '', ''
    parts = []

    def flush():
        nonlocal run
        if run:
            parts.append("'" + run.replace("'", "''") + "'")
            run = ''
    for ch in line:
        if ' ' <= ch <= '~':
            run += ch
            if len(run) >= 180:
                flush()
                parts.append(None)
        else:
            flush()
            parts.append(''.join('#$%02X' % b for b in ch.encode('utf-8')))
    flush()
    while parts and parts[-1] is None:
        parts.pop()
    if not parts:
        return "''"
    for p in parts:
        out += ' +\n      ' if p is None else p
    return out


def wrapped(items, width=150):
    out, cur = [], ''
    for i in items:
        if cur and len(cur) + len(i) + 2 > width:
            out.append(cur)
            cur = ''
        cur += ('  ' if cur else '') + i
    return out + [cur] if cur else out


def make(phosphor):
    docs = os.path.join(phosphor, 'docs')
    reference = sections_of(read(os.path.join(docs, 'language-reference.md')))
    by_name = {}
    for name, text in reference:
        by_name.setdefault(name, text)

    guide = []
    for want, most in SECTIONS:
        found = [n for n in by_name if n == want or n.startswith(want + ' ')]
        if len(found) != 1:
            fail('the language reference has no section "%s", or more than one' % want)
        body = clean(by_name[found[0]])
        if most is not None:
            body = body[:most]
        if not body:
            fail('the section "%s" is empty' % want)
        guide += ['## ' + found[0], ''] + '\n\n'.join(body).split('\n') + ['']
    size = len('\n'.join(guide).encode('utf-8'))
    if size > MOST_GUIDE:
        fail('the guide has %d bytes, and more than %d is too much for each request' % (size, MOST_GUIDE))

    folder = os.path.join(docs, 'libraries')
    names, sigs = builtins_of(phosphor)
    told, calls = set(), ['## Every built-in', '']
    for f in sorted(os.listdir(folder)):
        if not f.endswith('.md'):
            continue
        found = calls_in(read(os.path.join(folder, f)), names - told)
        if found:
            told |= {re.match(r'[^(]+', c).group(0).lower() for c in found}
            calls += [f[:-3] + ':'] + ['  ' + c for c in wrapped(found)]
    left = sorted(names - told)
    calls += ['others, with the kind of each argument:']
    calls += ['  ' + c for c in wrapped(['%s(%s)' % (n, ' | '.join(sorted(sigs.get(n, ['...'])))) for n in left])] + ['']
    many = len('\n'.join(calls).encode('utf-8'))
    if many > MOST_NAMES:
        fail('the names take %d bytes, and more than %d is too much for each request' % (many, MOST_NAMES))

    examples = []
    for name in EXAMPLES:
        examples += ['<example file="%s">' % name] + \
            read(os.path.join(phosphor, 'examples', name)).rstrip('\n').split('\n') + ['</example>', '']

    pages = []
    for name, text in reference[1:]:
        body = clean(text)
        if body:
            pages.append(('language: ' + name.lower(), '\n\n'.join(body).split('\n')))
    for f in sorted(os.listdir(folder)):
        if not f.endswith('.md') or f.lower() in ('readme.md', 'index.md'):
            continue
        lines = []
        for name, text in sections_of(read(os.path.join(folder, f))):
            body = clean(text)
            if name is None:
                continue
            lines += ['## ' + name, ''] + '\n\n'.join(body).split('\n') + ['']
        pages.append((f[:-3], lines))

    lines = guide + calls + examples
    index = []
    for name, body in pages:
        index.append((name, len(lines), len(body)))
        lines += body

    o = ['unit uaiguide;', '',
         '{ GENERATED by tools/gen-guide.py from the pages of Phosphor. NEVER EDIT BY HAND:',
         '  the script says what goes in it, and --check is a gate of both build scripts. }', '',
         '{$mode objfpc}{$H+}', '', 'interface', '', 'type',
         '  TGuidePage = record', '    Name: String;', '    First, Count: Integer;', '  end;', '',
         'const',
         '  { The first lines are the guide; then the names, then the programs. }',
         '  GuideEnd = %d;' % len(guide),
         '  NamesEnd = %d;' % (len(guide) + len(calls)),
         '  ExamplesEnd = %d;' % (len(guide) + len(calls) + len(examples)),
         '  GuidePages: array[0..%d] of TGuidePage = (' % (len(index) - 1)]
    o += ['    (Name: %s; First: %d; Count: %d)%s' % (pascal(n), a, c, ',' if i < len(index) - 1 else ');')
          for i, (n, a, c) in enumerate(index)]
    o += ['', '  GuideLines: array[0..%d] of String = (' % (len(lines) - 1)]
    o += ['    ' + pascal(x) + (',' if i < len(lines) - 1 else ');') for i, x in enumerate(lines)]
    o += ['', 'implementation', '', 'end.', '']
    return '\n'.join(o), (size, many, len(left)), len(pages)


def main():
    args = [a for a in sys.argv[1:] if a != '--check']
    if len(args) != 1 or not os.path.isdir(os.path.join(args[0], 'docs', 'libraries')):
        fail('give the folder of Phosphor')
    target = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'src', 'ai', 'uaiguide.pas')
    text, size, pages = make(args[0])
    if '--check' in sys.argv:
        if not os.path.exists(target) or read(target) != text:
            fail('uaiguide.pas is NOT current. Run: python tools/gen-guide.py ' + args[0])
        print('uaiguide.pas is current (a guide of %d bytes, names in %d, %d of them in no table, %d pages)' % (size + (pages,)))
        return
    with open(target, 'w', encoding='utf-8', newline='\n') as f:
        f.write(text)
    print('wrote uaiguide.pas (a guide of %d bytes, names in %d, %d of them in no table, %d pages)' % (size + (pages,)))


main()
