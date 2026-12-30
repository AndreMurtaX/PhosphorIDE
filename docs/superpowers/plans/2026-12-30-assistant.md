# The assistant: implementation plan (stage 2)

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Steps use
> checkboxes. Executed natively, in one session, with an independent judge at the end.

**Goal:** a person says in plain words what they want, and gets Phosphor code that was
checked and run, as differences to accept.

**Architecture:** the units under `src/ai/` have no LCL and are pinned by
`phosphoridetest`; one worker thread talks to the service and runs the tools; the panel
takes its events from a timer. The program is never touched before the person accepts.

**Tech stack:** Free Pascal 3.2.2, LCL, SynEdit, FCL (`fpjson`, `fphttpclient`), WinHTTP.

**Spec:** `docs/superpowers/specs/2026-12-30-language-and-assistant-design.md`

## Global constraints

- The editor never links the engine; checks and runs are child processes.
- The UI thread never blocks. Zero errors, warnings and notes on the three systems.
- No new library. `HtmlTlsVerify.pas` (MIT, HtmlViewerLaz) is a source file, and says so.
- A key is only in the keyring, in the memory, and in the header of a request to its service.
- Of OctaFlex: only the conversation, the services, the keys and the draft.
- `bin/phosphoridetest` stays hermetic: the simulated service is a socket it opens itself,
  and running a program is a check of `phosphorcontract`.
- Tests with a real service: only stage 4, with the owner's key and his yes.

## Review focus

1. The person types in the program while the AI works: accepting must not lose what they
   typed. The card says so and does not accept that file in silence. (Task 3, 7)
2. A program that never ends, or prints without end: stopped, and what it said is cut. (Task 4)
3. A program that waits for `input` that was not given: it ends, and the AI is told. (Task 4)
4. The connection drops in the middle, or Stop is pressed: the draft and the conversation
   stay, and "go on" works. (Task 6)
5. A tab with no name, and a tab closed while the AI works. (Task 3, 7)

## Files

| file | what it answers |
|---|---|
| `src/ai/uaiservices.pas` | which services and models there are, and what they cost |
| `src/ai/uaikeys.pas` | a key in the keyring of the system |
| `src/ai/uaiclient.pas` | one request, its events, its failures in words |
| `src/ai/HtmlTlsVerify.pas` | the certificate of the server, on Linux and macOS |
| `src/ai/uaidraft.pas` | the texts of the program in memory, and the changes |
| `src/ai/uairun.pas` | the copy, and a child confined to it |
| `src/ai/uaiguide.pas` | GENERATED: what the AI knows, and what `look_up` answers |
| `src/ai/uaiassistant.pas` | the conversation with the service, and the tools |
| `src/ai/uaitalk.pas` | what the person reads, and its record on disk |
| `src/ai/uaidiff.pas` | the differences between two texts, by line |
| `src/ai/uaiattach.pas` | a picture, a PDF or a text as a part of a message |
| `src/uaipanel.pas`, `src/uaiforms.pas` | the panel; the key and the differences |
| `tools/gen-guide.py` | writes `uaiguide.pas`, with `--check` |

### Task 1: Phosphor without the network (`../Phosphor`, branch `no-network`)

**Produces:** `phosphor --no-network [--sandbox d] file.bas`: every request of the http
package fails at once with its own error code; named in `--help`, in `docs/libraries/http.md`
and in `docs/embedding.md`. `HttpNetworkOff: Boolean` in `PhosphorHttpLib`, set by the host only.

- [x] Test in `phosphorhttptest`: with it on, `http_get$` of a server this test opened
  answers `""`, `http_error()` is the new code, and the server saw no connection.
- [x] Implement, run Phosphor's own gates, commit, push the branch. `main` waits for the owner.

### Task 2: services, keys and the connection

**Produces:** `TServiceKind`, `TModelInfo`, `TModels`, `ReadSecret/WriteSecret/DeleteSecret/Wipe`,
`TAiClient.Send(Body: TJSONObject): TAnswer`, `.Fetch(...)`, `.Stop`, `TEventReader`, `TUsage`, `TFailure`.

- [x] Tests: events cut at every byte give the same content; a tool call whose JSON is cut
  becomes `INVALID_JSON`; each status gives its failure; `WithoutKey` takes the key out;
  `IsThisComputer` refuses `http://127.0.0.1:1@evil`; a key of one service is told from
  another; a simulated service answers, answers 429 with a wait, closes in the middle, and
  redirects, and **the key is not sent to the second address**; Stop ends a wait in under 2 s.
- [x] Implement, commit.

### Task 3: the draft

**Consumes:** `ScanProgram`, `IncludedPath`. **Produces:**
`TAiDraft.Sync(const Files: TAiSourceArray): String`, `Listing`, `Read`, `Write`, `Replace`,
`Remove`, `Changes: TAiChanges`, `Accepted`, `Undone`, `Discard`, `Permit(Path)`,
`IncludeDefect: String`, `Materialize(Folder)`, `CanRun`. `EAiAsk` (a file that needs a yes).

- [x] Tests: the root is the nearest folder that holds everything; `..`, a drive, a hidden
  name, `x.db`, `id_rsa`, `a.pem` are refused; a file of the folder that is not of the
  program raises `EAiAsk`, for reading and for writing over it; `include "secret.txt"` written
  by the AI is a defect before anything is compiled; an edit whose text is there twice is
  refused; a program changed by the person after the AI changed it is said, and marked
  `Moved`; no name gives `program.bas`.
- [x] Implement, commit.

### Task 4: running the copy

**Produces:** `RunConfined(const What: TRunRequest; out Said: String): TRunEnd`, and
`StopRun`. `TRunEnd = (reDone, reTooLong, reTooMuch, reStopped)`.

- [x] Tests, in `phosphorcontract`: a good program; an error, with its line; a loop without
  end is stopped at the limit; 100 MB of output is cut; `input` with and without lines; a write
  outside the copy fails, to an absolute path and through `..`; `http_get$` fails; no variable
  of the environment that looks like a key is seen by the child.
- [x] Implement: low integrity and a job (Windows), Landlock (Linux), `sandbox-exec` (macOS),
  and `--sandbox --no-network` on all. A host without `--no-network` only checks. Commit.

### Task 5: what the AI knows

**Produces:** `AiGuide: String`, `AiLookUp(const Name: String): String`.

- [x] `tools/gen-guide.py ../Phosphor [--check]`, from the reference and the library pages.
- [x] Tests: the guide is under 40 KB; every fenced program in it compiles (contract);
  no `REM` and no `endif` in it; `AiLookUp('left$')` has its signature; every built-in has an answer.
- [x] Both build scripts run `--check`. Commit.

### Task 6: the conversation with the service

**Produces:** `TAiAssistant.Ask/Stop/Answer/Take/AsJson/FromJson`, events
`aeWords aeStep aeBad aeAsk aeUsage aeEnd`; `TTalk`; `KeepTalk/KeptTalk/ForgetTalk`.

- [x] Tests with the simulated service: write, check, correct, end; a refusal takes the
  request out; the limit of errors; Stop in the middle and go on; a question answered no; a
  conversation saved and read; no key in the record.
- [x] Implement, commit.

### Task 7: the panel

- [x] Panel at the right, F2, View menu; cards painted by us; request box, attach, Send/Stop,
  model, key, cost; first-time notice of what goes to the service.
- [x] `Explain`, `Change` over a selection; `Fix with AI` on a row of Problems.
- [x] Differences by file, accept or discard, one or all; accept through the editor, save,
  Undo for the set.
- [x] `--selftest` constructs all of it. A lane script drives it on a virtual screen
  against a simulated service. Commit.

### Task 8: proof

- [x] The five gates on Windows, Ubuntu 24.04, Ubuntu 26.04 and macOS.
- [x] An independent judge; three rounds at most. Documents: README, `docs/assistant.md`,
  `docs/building.md`, CLAUDE.md.

## What the judge left, minor and known

Three rounds: fifteen defects, six, and PASS. These stay:

- After an end with errors and the editor closed and opened, a new request that the service
  sends back brings the one before it to the box too.
- With two requests stopped before any answer, then the editor closed and opened, the first
  stays on the screen and the AI does not have it.
- An attachment is not in the record, so a request that comes back in another day has none.
- A file that the AI empties is saved with one line break.
- `Save As` leaves the changes that wait with the old file, and does not say so.
- Nobody saw the panel on the screen of Windows or of the Mac, and no real model answered yet.

## What came out different

- The host is reached by a third class, `TAiRunner`, because neither of the two there can
  confine a child. CLAUDE.md says so now.
- A file outside the program is asked for with an event and an answer, not with a dialog
  from the thread.
- The guide has a unit that reads it, `uailookup.pas`, and the cards one that paints them,
  `uaitalkview.pas`.
- The commands are in a menu of their own, `Assistant`: there is no View menu.
- Differences and attachments were written here, and not taken from OctaFlex.
