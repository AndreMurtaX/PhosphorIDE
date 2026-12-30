# The language of today, and an assistant that writes it

Approved by the owner on 2026-12-30. His approval covers the four stages, the order, and
publishing in this repository (MIT) the adapted parts of OctaFlex's assistant, which is
otherwise private: the conversation, the services, the keys and the draft.

## Why

The language moved a long way after this editor's last commit (2026-10-10): `sub`, records,
`for each`, `include`, default values, headers of several lines, arrays of every kind,
charts, games, sound. The editor must know all of it. And a person should be able to say
what they want in plain words and get Phosphor code that was checked, in the way the
assistant of OctaFlex Studio already works.

## Goals

1. Everything the editor knows about the language is true of today's Phosphor.
2. A person who does not program asks for a program, sees the differences, and accepts.
3. A person who programs gets help with one error or one piece of code, without leaving
   the editor.

## Not goals

- Completion written by an AI while typing.
- Phones. A version of the editor in other languages than English.
- A project system. The unit of work is the open file, what it includes, and its folder.

## What would be a failure

- The assistant changes a file without the person accepting it.
- A key reaches a file, a log, the screen, a program that is run, or another service.
- The editor freezes while a service answers or a program runs.
- The editor hides text, or jumps to a wrong line, because it misread a new construct.

## Constraints

- **The editor never links the engine** (CLAUDE.md). Checking and running are child
  processes, the assistant's included.
- **The UI thread never blocks.**
- **No new library.** The LCL, SynEdit and the FCL. OctaFlex's panel is drawn by
  HtmlViewerLaz and BGRABitmap, so the panel here is written again, over the LCL.
- **Facts about Phosphor are extracted, not typed.** That includes what the AI is taught.
- Windows, Linux and macOS (Apple silicon). Zero warnings and notes.

## Approaches to the assistant

| | gives | costs |
|---|---|---|
| **Adapt OctaFlex's engine (chosen)** | a loop already proved with real requests | two copies that evolve apart; the panel is new |
| One library for both programs | one copy | ties a public project to a private one; both must be tested for each change |
| Drive Claude Code from outside | little code | a second installation, no differences in the editor, one company only |

## Stage 1: the language of today

1. **Names.** `tools/gen-keywords.py` follows the registry as it is now. New contextual
   keywords: `sub endsub type endtype each in include`. The three compiler tables the
   script does not extract (reserved words, compound words, special forms) get a check
   that reads them from the Phosphor source, so that the next `endsub` is a red build.
2. **Blocks.** `sub` and `type` fold and match. `sub`, `type`, `endsub`, `endtype` are
   words only in their place, by the rules of the compiler: `sub = 1` is an assignment.
3. **Lines that go on.** A line break inside `( )` or `[ ]` is a space, so one line is no
   longer enough state. The walk takes the depth of brackets from the line before, and the
   highlighter keeps it in its range.
4. **Outline and go to definition.** Subs, types, and the whole header of a routine: its
   parameters with default values, `local` and `const`, over several lines, by the grammar
   in Phosphor's `docs/language-reference.md`, "The header of a routine". A call matches
   by the range of counts a routine takes. A name in an included file opens that file.
5. **Balloon.** For routines of the program and constructors of types too, with the default
   values shown. It goes on working when the call is on several lines.
6. **Fields.** After `e@.` the fields of the types in the buffer and its includes.
7. **Included files.** An error in one is a place to jump to. `setBreakpoints` is sent for
   each file that has breakpoints, not only the one that runs.
8. **macOS.** Build, tests and self-test on the Mac mini.

## Stage 2: the assistant

- **Where.** A panel at the right of the editor (`Assistant`, F2 unless it is taken), beside
  a line that moves. It does not block the editor.
- **The conversation** is in cards, the person on the left and the assistant on the right,
  in light and dark. It is kept for each program, outside its folder.
- **Requests**: free text; `Explain` and `Change` over a selection; `Fix with AI` on a row
  of Problems, which sends the message, the line and the program.
- **The draft.** In memory, taken from the editors, so that text not saved is in it. Tools
  for the AI: `read_file`, `write_file`, `edit_file`, `delete_file` (only its own),
  `look_up`, `check_program`, `run_program`. Paths stay inside the folder of the program;
  hidden files, keys and databases are never read.
- **Checking.** A copy in a folder of ours. `check_program` is `phosphor compile --check`;
  `run_program` is `phosphor --sandbox <copy> ...` with a limit of time and of output, and
  the input the AI gives. The environment of the child carries no key.
- **The end.** The differences by file, accepted or discarded, all or one. Accepting goes
  through the editor, so Ctrl+Z takes it back, and line endings stay as they were.
- **What the AI knows.** A guide of about 25 KB, generated from Phosphor's own pages, with
  the style of the owner: blocks end in two words, `for` ends in `next`, a comment begins
  with an apostrophe. Then every name with its signatures, and two whole examples.
  `look_up` gives the section of a library page. The guide is made by a script with
  `--check`, as the word tables are.
- **Services**: Anthropic first, OpenRouter, DeepSeek, Ollama. A key for each, in the
  keyring of the system. The window says whose key it asks for. Cost shown, Stop at once.
- **Attachments**: pictures, PDFs and texts, as in OctaFlex.
- **Before the first request** the panel says what goes to the service: the program, what
  it includes, and what the person attaches.

### Decided after the builder's review (2026-12-30), the builder's calls

- **The program is the active tab**, with what it includes. A tab with no name is saved
  first, by the usual dialog, when the first draft is accepted; until then it is a file
  called `program.bas` in the draft and has a conversation of its own.
- **The copy keeps the shape of the tree.** Its root is the nearest folder that holds the
  program and everything it includes, so `include "../lib/x.bas"` works. If that folder is
  the root of a drive or the home of the person, the program is only checked, not run.
- **The AI reads the program, what it includes, what it wrote itself and what was attached.**
  Any other file of the folder is a question to the person, by name, in the conversation.
  The names it writes in an `include` are held to the same rule before anything is
  compiled, because an error of the compiler may quote the text of the file it opened.
- **Accepting saves**, as in OctaFlex, because Run reads the disk. The card has an Undo for
  the whole set, which also removes files that were created; Ctrl+Z goes on working.
- **A program the AI runs has no network.** `--sandbox` limits files only, so Phosphor gets
  an option that turns the network off, made with the command of stage 3. A person may
  allow it for one conversation.
- **Only what the owner named is taken from OctaFlex**: the conversation, the services, the
  keys and the draft. Differences and attachments are written here, unless he says that
  they may be published too.
- **Certificates.** The check of the server's certificate comes with the services, whole.

## Stage 3: the AI sees the program

A program with a window, or a game, does not end by itself. Phosphor gets a command that
opens it, takes a picture after a while and closes it. Its design is written in that
repository, as part of this work. It covers windows and games on the three systems, takes
more than one picture when asked, and accepts keys, or a game would only show its title. Until then `run_program` refuses such programs and says why, and the AI is
told to say to the person that nobody has looked at the screen.

## Stage 4: the proof

Twenty requests in Portuguese, from text to a game, each with an automatic check of what
the program must do. At least 18 good. A simulated service runs in the tests; the real one
runs only with the owner's key and his yes, for one model that he chooses and with a limit
of cost. Stage 2 goes to `main` only after it.

## Tests

- `phosphoridetest`: every rule above that is about text. Hermetic.
- `phosphorcontract`: every construct above, compiled by the real `phosphor`, so that the
  editor's idea of what is legal is compared with the compiler's.
- The scanners run over all the `.bas` of both repositories: each file must end with no
  open block, as the compiler says of it.
- A test that uses the real mouse or keyboard waits for the owner to be away.
- Independent judges review each stage before it goes to `main`.

## Left to the builder

Names of units, the look of the panel within the rules above, the wording of messages.
