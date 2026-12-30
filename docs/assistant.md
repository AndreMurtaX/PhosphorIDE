# The assistant

`F2` opens it, at the right of the program. You say what the program should do, or what to
change in it. An AI writes, the program is checked, the errors go back to the AI, and you
get the differences. **Nothing changes in your files before you accept.**

## What it needs

- **A service and a key.** Anthropic, OpenAI, Google, OpenRouter, DeepSeek, or **Ollama**,
  with a model in your own computer and no key. OpenRouter gives the models of many companies
  with one key. The button with the name of the model opens the settings.
  The use is charged by the service, on your key; the panel shows what the conversation
  cost so far, when the service or its prices tell. For OpenAI, Google and DeepSeek it is
  counted here from their price lists, read on 2026-12-30, so the bill of the service is the one
  that is right. Gemini 3.8 Flash has the price it takes on 2027-01-01. An answer of OpenAI that
  was stopped in the middle is charged by it and is not in the sum, for it tells the use only at
  the end.
- **A `phosphor`**, to check what was written. To also *run* it, the host has to know
  `--no-network` and `--no-clipboard`, and to see a program that opens a window, `phosphor look`. One that does
  not is used for what it can, and the AI is told so.

**The key** is kept in the keyring of the system: Windows Credential Manager, the Keychain
of the Mac, or the Secret Service of a Linux desktop. It is never in a file. Where there is
no keyring, it stays in the memory until the editor closes.

## What leaves your computer

To the service you chose, and to no other: your request, the program in the tab, the files
it includes, what you attach, what the program printed when it ran in the copy, and the
pictures of its window. They are of that window alone, never of your screen. The AI
may ask for another file of the folder; you see its name, and it is read only if you allow
it. Hidden files, keys and databases are not even asked for. With Ollama nothing leaves: the
models that Ollama runs in its own servers are not offered here.

What the service does with it is in its own terms. Two things are worth knowing:

- **Google without billing.** On its free tier Google uses what you send to improve its
  products, and people may read it. With billing on, it says that it does not. The settings
  say so beside the key. Not every model answers without billing, and each has a limit for
  a day, which may be spent in two or three programs. The cost that the panel shows is then
  what it would have been.
- **OpenAI** is asked to keep no conversation (`store` is false). The editor sends the whole
  of it again at each step, as it does to every service.

A conversation may go on with another service: the new one gets the texts, the pictures and
the steps, and not what the one before it thought.

## A request

| | |
| --- | --- |
| Enter, Shift+Enter | sends; begins another line |
| Attach... | a picture, a PDF or a text. A picture may also be pasted in the box |
| Stop | stops at once. Send with the box empty goes on from there |
| Explain These Lines | in the menu of the editor and in Assistant; changes nothing |
| Change These Lines... | puts them in the box, and you say how |
| Fix This Problem | in the menu of a row of Problems |

Each program has its own conversation. It goes on while you look at another tab, and it is
there when the program opens again. New begins another. A tab of a file that the program
includes keeps the conversation of the program.

You may type while the AI works. When you and it changed different parts of a file, both
changes stay. When it was the same part, the row has **(!)** and accepting asks first.

A program has to be in UTF-8. The assistant does not read a file in another encoding, and
says so. When a conversation gets too large for the model, your request comes back to the
box: accept what you want to keep, and begin another one with New.

## Accept, discard, undo

See... shows the lines that come (`+`) and go (`-`). Accept puts the change in the editor
and saves the file; a new file is created and opened. `Ctrl+Z` takes it back like anything
you typed, and breakpoints stay on their lines. **Undo** takes back the whole set that was
last accepted, in every file of it, and keeps what you typed in other parts since then. A
file that the AI created, and you or another program changed, is not removed. What could not be taken back stays
in the set, and Undo may be tried again. When another program wrote the file after it was
opened here, Accept and Undo ask before they save over it.

## How the program runs

In a copy, for ten seconds at most, inside two fences: the host's own (`--sandbox` and
`--no-network`, `--no-clipboard`) and the system's. On Windows that is a process of low integrity in a job;
on Linux, Landlock; on macOS, `sandbox-exec`. It sees none of your environment variables. A
system that cannot do this does not run it. The settings can allow the network for one
conversation.

**A program that opens a window, or a game, runs where nobody sees it**, for thirty seconds at
most. The AI presses keys, clicks and types, gets up to four pictures at a time, and corrects
what it sees wrong. Nothing appears on your screen and nothing takes your keyboard. A model
that takes no pictures gets only what was printed. Each picture is part of the conversation
from then on, and is paid for as one. A mistake in the steps, or a computer that cannot draw,
is told to the AI and is no attempt of the three. Nor are two errors in the same answer two
attempts: the AI had not seen the first. On Linux the program is told of your
display, and the system does not separate one window of it from another; what keeps it apart
is Phosphor, which has no function that reads the screen or the keyboard of another program.

What you copied is out of its reach: the clipboard of the program is one of its own, which
begins empty, or there is none.

## Where things are

Beside the preferences, in `assistant/`: one record for each program, with the texts of the
conversation and without the key. New erases the one of that program. `assistant/copies`
holds the copies, and is emptied at every start.

## For who works on the editor

| | |
| --- | --- |
| `src/ai/uaidraft.pas` | the texts, the permissions, the merge |
| `src/ai/uairun.pas` | the copy and its fences: the third way to the host |
| `src/ai/uaiassistant.pas` | the conversation and its eight tools, in a thread |
| `src/ai/uaiclient.pas`, `uaiservices.pas`, `uaikeys.pas` | the connection, the services, the keyring |
| `src/ai/uaiprotocol.pas` | OpenAI and Google: the request and the answer, each in its own format |
| `src/ai/uaiguide.pas` | what the AI is told of Phosphor. **Generated** by `tools/gen-guide.py` |
| `src/ai/uaidiff.pas`, `uaiattach.pas`, `uaitalk.pas` | differences, attachments, the record |
| `src/uaipanel.pas`, `uaitalkview.pas`, `uaiforms.pas` | what is on the screen |

Everything in `src/ai` is without the LCL, and `phosphoridetest` checks it with a service
that is not one. The panel is driven by `tools/lane/steps-assistant-linux.txt` against
`tools/lane/fake-model.py`, which answers as Ollama would: no key, no cost, no network.
