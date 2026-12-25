# The REPL on a desktop

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). Not built: `interrupt` (section 2), and holding a value of
any type in a variable (section 3). The Windows console's part of section 4 is written and not run yet.

`snakehead repl` was built for a board on a cable ([microcontroller.md](microcontroller.md), section
8). This note is about using it at a desktop every day, as one uses `python`, on the same VM and with
the board's use as it was. CPython 3.14's prompt is the model: where this note says nothing, what it
does is meant.

## 1. What a session is

The host (the compiler) reads, checks and compiles; the device (the VM) runs and keeps the values.
The host keeps **cells**, a top-level statement each, as syntax trees:

- a definition (`def`, `class`, an import, `x: T = v`) stays, as later chunks are checked against it;
- a statement that ran is done with: it leaves the names of its variables. It is kept only where it
  made a function value (a lambda, a generator expression), whose code may be compiled again.

**What is typed code and what is dynamic.** The prompt is dynamic code (section 9.8 of the VM's
note). Unannotated names are `Any`: `x = 5`, then `x = "s"`. Annotated names keep their types and are
checked, so a typed function can be tried at the prompt as it is in its file, fixed widths
included; that is what this prompt has and CPython's has not, and it is why annotations are
not simply dropped. A container's are, though (`Dynamic.erase_hints`): an untyped list given for a
`list[int]` is converted, which is a copy, and `def add(xs: list[int]): xs.append(1)` would leave its
caller's list as it was. With them go the type parameters: `class Box[T]` is `Box`. An imported module is typed or dynamic by its own file. `--typed` makes the
prompt typed as well.

**A name bound again** means the new thing everywhere, as in CPython, where a function looks a
global up when it runs. Here code names a function directly, so:

| What | After `def f` or `class P` is typed again |
|---|---|
| a function, method, lambda or nested function that mentions the name | compiled again; the VM puts it in its earlier code's place, also in the values made of it |
| one that no longer checks (`f` takes another argument) | raises a `TypeError` with the checker's message when called; checked again at the next change of a name in it |
| `h = f` made before | the first `f`, which looks its own globals up anew |
| an object of the first `P` | of the first `P`: its fields and methods, `isinstance(p, P)` false |
| `class Q(P)` typed before | derives from the first `P` |
| `def g(p: P)` typed before | takes the first `P`: an object is laid out by its class, and typed code reads fields by place |
| a generator that has started | goes on in the code it began in |

The last two differ from CPython ([differences.md](../differences.md)).

**A name not bound yet.** CPython takes `def g(): return f()` before there is an `f`. The checker
refuses it, which is right for a file and wrong at a prompt, where helpers are often typed second.
At the prompt reading such a name compiles to raising its `NameError`, and binding it is a name bound
anew, which compiles the function again. A variable that may or may not be bound (`if c: x = 1`, a
`global x` in a function, a statement that raised) starts with a word no value has, and its reads test
for it. `del x` unbinds a name in the same way.

**A definition that raises** (a class's body, a default value, a decorator) binds nothing, as CPython's:
the name keeps what it had. Its code stays on the device under a number that is not used again.

## 2. The protocol

A chunk is `SHRP`, a length and an image; the answer is the output, then `\x1e`, a status and a
newline. What is added is asked for by the host and may be missing: a device that knows none of it
works as before.

- **What the device can do.** The host's first message is an empty chunk: `SHRP` and length 0.
  A device from before this note answers it as an image it refuses (status 3), and the host uses none
  of the additions. A new one answers status 0 and, before the mark, a line with its features by name.
  A board's banner comes before that answer, so the host reads up to the first mark.
- **`lines`**: tracebacks show source lines, which the host puts into the images. A board does not say
  it: they take RAM there.
- **`shown`**: the device keeps the last value shown (`_`).
- **`exit`**: status 4 and the exit code (`\x1e4 3`), for a `SystemExit` that leaves a chunk. Without
  it the host knows `exit()` and `quit()` only as they are typed.
- **`escaped`**: a `\x1e` that the program writes comes as two, so that no output is taken for the end
  mark; and what the host itself asked for is told apart from what the program prints meanwhile: an
  answer comes between `\x1eA` and `\x1eZ`. Without it (a board from before it) there is no completion
  of attributes, and `help(x)` of a value evaluates it with its output not shown.
- **`signal`**: on this machine SIGINT (Windows: the console's Ctrl-C) reaches the VM by itself,
  as a program's does; it raises `KeyboardInterrupt` at the next safe point, and ends a sleep. While
  no chunk runs the device ignores it.
- **`interrupt`** (not built): over a serial line the host sends the byte 3, which a board reads at its safe
  points; a board without this feature cannot be stopped, and the host says so and offers to leave.

What completion and `help()` ask is a chunk like any other, which gives a str to a hidden built-in
(`Dynamic.answer_name`) that writes the answer. Completion's shows nothing of what it prints or raises;
`help(f())`'s calls `f` once and shows both.

## 3. The basics

- **`_`** is the last value shown, unless the session binds `_` itself. It is a variable of the
  session set by the instruction that shows a value.
- **`exit()`, `quit()`, Ctrl-D**, and `exit` alone, which says how to leave. `sys.exit(n)` and
  `raise SystemExit(n)` end the session with that status.
- **Ctrl-C** stops what runs, with its traceback, and keeps the session; at the prompt it drops what
  is half typed.
- **Tracebacks** name a chunk `<stdin>-N` and show its lines. The lines travel in the image, as a
  program's do.
- **The checker's errors** at the prompt are `File "<stdin>-N", line L`, the line, carets and one line of
  message. Its warnings are not shown there: they are about programs.
- **A value of any type in a variable.** Dynamic code refuses to hold a `Flag`'s value, and a `dict` or
  `set` of plain typed words that typed code made. Each is refused with an error now. They are gaps of
  dynamic code, not of the prompt, and are closed there one by one.

## 4. Editing

Where stdin and stdout are a terminal; else the lines are read as they are today, prompts included,
which is what the tests and a pipe use. No library: `compiler/ocaml/src/term` in OCaml, with a small C file
for what `Unix` lacks (the window's size; the modes of a Windows console, which then speaks the same
escape sequences).

- The **buffer is the whole chunk**, a list of lines, edited as one: the cursor moves over its lines,
  Enter in the middle or in an unfinished statement adds a line (indented as the one before, one level
  more after a colon), Enter at the end of a finished one runs it. "Finished" is the same function
  that reads a pipe's lines.
- **Keys**: those of CPython's prompt, which are Emacs's: arrows, Home, End, words, `^A ^E ^K ^U ^W
  ^Y`, `^L`, `^R` and `^S` to search, Up and Down through the history at the first and last line.
- **History** holds chunks, not lines. It is a file in the user's state directory
  (`$XDG_STATE_HOME/snakehead/repl_history`, `~/.local/state` without it; `%LOCALAPPDATA%` on
  Windows; `SNAKEHEAD_HISTORY` names another, or none when it is empty), one JSON string a line, so
  that a chunk of several lines is one entry. It is added to at each chunk, not rewritten at the end:
  two sessions at once lose nothing. The last 10,000 are kept: a session that finds many more writes the
  file anew beside it and moves it over. Adding and writing anew take the same lock.
- **Pasting** is bracketed: the text goes into the buffer as it is, empty lines too. A text of several
  statements is run a statement at a time, up to the first that raises; the last one's value is
  shown, as CPython's editor does it.
- **Width**: a wide character takes two columns, a combining one none, from the Unicode tables the
  runtime's are made from. The buffer is UTF-8, its positions are characters.
- **The terminal is given back** as it was however the REPL ends (TERM, HUP, a device that is gone) and
  while `^Z` has it stopped: its modes, and pastes no longer bracketed.
- **Drawing**: the whole buffer from its first line, only where it changed. Of a buffer higher than
  the window, the part around the cursor. The test types random keys and compares the screen with one
  drawn from nothing.

## 5. Completion

Tab (`compiler/ocaml/src/cli/complete.ml`): after `import` and `from`, the modules (the standard ones, those of
the current directory); after `from m import` and after a module's dot, the names its file binds;
after another dot, the attributes; else the keywords, the session's names and the built-ins. What the
candidates have in common is put in, a function's name with its `(`; a Tab that adds nothing lists
them under the text. Before a dot only names and plain attributes are read (`a.b.`): where `b` is a
property nothing is offered, since its code may take for ever or change something (CPython's prompt
runs it). Ctrl-C stops the device here too. The device answers by the value's run-time type,
in a chunk of its own that changes nothing of the session. For what dynamic code holds no value of
(a Flag's class) the definition's names are given.

## 6. dir(), help(), vars()

`dir()` and `vars()` without arguments are the session's names, which the host has: the chunk gets
them written out, with a test for a variable that may not be bound. `dir(x)` and `vars(x)` are
built-ins of the VM's dynamic code, at the prompt only. `help(x)` (`compiler/ocaml/src/cli/help.ml`) is the
signature as typed and the docstring, as CPython's pydoc lays them out: from the cell, for a
definition of the session's; from the module's file for an imported one. Of another value the device
says the type, and of a function the name, by which its definition is found. For a built-in it is the
address of CPython's documentation, whose texts are not copied.

## 7. Files and modules

- `snakehead repl FILE ARGS` (and `-i FILE`, CPython's spelling) runs the file, then prompts. Its
  directory is where imports look, and `sys.argv` is its name and arguments. One that raises or exits
  leaves the names it had bound.
  - A file of dynamic code (it says `# snakehead: dynamic`, or a function of it has a parameter without a
    hint) becomes cells, as if typed, so its definitions can be typed again. The statements go to the
    device many at a time, up to one that binds a definition's name again.
  - A file with hints is typed code, which its author wrote to be checked as such: a module of its own,
    named `__main__`, whose public names the prompt imports. There a name bound again at the prompt
    does not change what the file's functions call.
- `import mod` finds the program's modules beside the file, or in the current directory, as `python`
  does. Each is what its file was at its first import, whatever is written to the file since: the
  device has that code. One without hints is dynamic code, since inference would take the types from
  the calls typed so far, others at each line.
- `%reload mod`, or `importlib.reload(mod)`, reads the file again. All the module defines gets a new
  name on the device (`mod$2.f`), its top runs, and the session's functions that mention it are compiled
  again. The program's modules that import it are loaded again too, since their code names its
  functions; CPython leaves them. `from mod import f` means the new `f` without being typed again. What
  is laid out by a class of the module (a class derived from one, a variable of its type) cannot
  follow: its name is dropped, and the prompt says so. A module that does not check, or whose top
  raises, leaves the loaded one as it is.

## 8. Speed

The aim was a first prompt within 100 ms and a line within 30 ms, also after 200 chunks. Measured on
x86-64 Linux (a cloud machine of four cores), the best of several runs:

| | before | now |
|---|---|---|
| start, one line, end | 226 ms | 16 ms |
| a line in an empty session | 0.3 ms | 0.3 ms |
| a line after 200 chunks (100 functions, 100 variables) | 18 ms | 0.6 ms |
| a line that calls the last of a chain of 100 functions | 7.3 ms | 6.5 ms |
| a line after `import json` that does not use it | 26 ms | 0.3 ms |
| `json.dumps([1])` | 26 ms | 6.7 ms |

- **Start**: `runtime/vm/build.py` ran each time to find that the VM was built. It notes what it built
  (`shvm.made`), and the driver compares that and the sources' times itself.
- **Only what a chunk mentions is checked with it** (`program` in repl.ml): the cells it names, those
  they name, and the classes derived from a class among them, since whether a method is overridden
  depends on them. A line costs what it uses, not what the session holds.
- **A module's function bodies are left out** once the device has their code (`interface.ml`): what a
  chunk sees of a module is its signatures and classes. A body stays where something outside depends
  on it (a generator's, a generic's, one that sets fields or module variables). Modules are read and
  parsed once.
- **What was left out may matter.** The whole program is checked instead when an error is found, when a
  name the session binds is met as one nothing binds, and when a class is laid out otherwise than the
  device's (its fields' types, its methods' order).
- The session's own functions keep their bodies, which are few; the VM's tables by name are searched
  from their end. Neither shows in the figures.

## 9. Tests

- `tests/vm/repl_sessions.txt`: sessions whose output must be CPython's, typed into both.
- `tests/vm/repl.txt`: what differs, with the output expected. Both also run against a board.
- `tests/vm/repl_files`: programs run before the prompt, as `python -i` runs them; and `%reload`, in
  `tests/vm_test.py`, which also prints the times of section 8 and fails where a line takes much
  longer after 200 chunks than before them.
- `compiler/ocaml/tests/history`: sessions at once that add to the history while others write it anew.
- `tests/repl_tty_test.py`: a pseudo-terminal. Keys go in; what is compared is the screen, by a small
  terminal in the test that knows the sequences the editor writes. Not on Windows.
