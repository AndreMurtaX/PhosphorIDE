A desktop editor for **Phosphor BASIC**: tabs, a purpose-built highlighter, folding,
an outline, completion, signature help, find and replace across a tree, an integrated
REPL, a step debugger, and an assistant that writes programs with you.

**It needs Phosphor 0.2.0 or later**, which is [a download of its own](https://github.com/AndreMurtaX/Phosphor/releases/tag/v0.2.0).
See *Get it running*.

## What changed since 0.1.1

- **The assistant (`F2`).** You say what the program should do, and an AI writes it: with
  your own key of Anthropic, OpenAI, Google, OpenRouter or DeepSeek, or with a model of
  Ollama in your computer. The program is checked and run in a confined copy, the errors
  go back to the AI, and it sees the window of a program that opens one. **Nothing changes
  in your files before you accept**, and one Undo takes the whole set back. The key is kept
  in the keyring of the system, never in a file; the service charges its use to you.
  `assistant.md`, in the archive, says what leaves your computer.
- **The language of today.** `sub`, `type`, `for each`, `include`, blocks closed in two
  words, default values, and headers of many lines: in colour, folding, outline,
  completion, `F12`, errors and breakpoints. A program may be more than one file.
- **Light and dark**, in every window: Tools > Theme, or as the system.
- **An icon**, and a changed line that stops being yellow in the gutter once it is saved.
- **The box around the end of a block** holds the whole of `END WHILE`, not only `END`.
- **The signature hint** no longer erases the title of the window.

## Get it running

1. Download the archive for your platform below and unpack it. There is no installer;
   `phosphoride` is a single binary.
2. **Get a `phosphor` binary.** This is an editor for an interpreter it does not
   contain, and that is deliberate: a BASIC program that loops forever or exhausts
   memory has to take *its own* process down and leave the editor holding your unsaved
   work. Download [Phosphor 0.2.0](https://github.com/AndreMurtaX/Phosphor/releases/tag/v0.2.0),
   unpack it, and put `phosphoride` in its folder or say where it is in Preferences.
   With 0.1.0 the new parts of the language are errors, and the assistant checks a
   program without running it.
3. The editor looks for it in six places, in order: **Tools > Preferences**, then
   `$PHOSPHOR_HOST`, then beside `phosphoride` itself, then `../Phosphor/bin/`, then
   your `PATH`, then the usual install directories. Preferences shows which one it found and
   where it came from.

**Without a host** the editor opens, edits, highlights, folds, outlines, completes and
searches. It cannot run, check syntax, compile, pack or debug, and the menu items for
those say so rather than failing quietly.

**On Linux you almost certainly have to install one package first.** The binary is
built against **GTK 2**, which has not been part of a default desktop install for
years — measured on a stock Ubuntu 24.04 on 2026-09-18, it does not load at all:

```
libgdk-x11-2.0.so.0 => not found
libgtk-x11-2.0.so.0 => not found
```

Nothing appears when you double-click it, and nothing says why. One command fixes it:

```
sudo apt install libgtk2.0-0
```

(or your distribution's equivalent — the package may carry a `t64` suffix, which apt
resolves for you). The `smoke` workflow runs exactly that command on a clean runner and
then starts the editor, so this instruction is tested rather than remembered.

Building against GTK 3 or Qt5 instead would remove the step. It is not done, and it is
not a line of configuration: the LCL widgetset is chosen at build time and every visual
assertion in this project — the gutter marks at two resolutions, the toolbar's light and
dark readability, thirty-odd driven lane cases — was measured under GTK 2.

## What works

Running with live output and a Stop that works on a program that will not finish;
answering `INPUT` from the row under the transcript; diagnostics you can double-click
to land on the line; breakpoints that follow your edits, with conditions the host
evaluates; stepping over, into and out; panes for variables, the call stack and
watches; and a REPL you can send the selection to.

`getting-started.md` travels in the archive and walks the first program and the
first debug session.

## What this release is built from

Every artifact here comes from a run that passed all five gates on both platforms:
`lazbuild` at `-vewn` with **zero** errors, warnings and notes in the Release mode;
the unit checks; the contract test **against a real `phosphor` binary** the run built
itself; `--selftest` constructing every form under a timeout; the generated units
current; and every `file:line` citation still pointing at what it claimed.

The Release build is about 6 MB against the debug build's 48 MB, and it is the mode
`-O3` flow analysis actually looks at.

## Known, measured, and written down

- **There is no download for macOS.** The editor builds there from its source, on Apple
  Silicon, and passes its checks; nobody has used it on the screen of a Mac yet.
- **On Linux the assistant keeps a key only with libsecret and a keyring**, such as
  gnome-keyring. Without them the key stays in memory until the editor closes.
- **A breakpoint condition is recompiled on every hit**: 0,04 ms on a small program,
  2,3 ms on a 606-line one. The cache is proven and not built.
- **`evaluate` refuses every function call you write**, because the engine's registry
  cannot say whether a function has an effect. The three the compiler generates from
  bracket syntax do answer.

MIT. `docs/roadmap.md` has all thirty-one items and what each one cost.
