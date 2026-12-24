# The runtime's output, without stdio

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: steps 1 and 3 are built, and step 2 but for traces.** `print()`, `sys.stdout` and `sys.stderr`, reports and fatal errors go through one small stream of the runtime's own, with its own buffer, and no longer through C's `FILE`. In the end the
runtime and the generated C++ need neither `<cstdio>` nor `<iostream>`. (The files of a program, `stdlib/io.py`, have buffers of their own over descriptors already.)

## Before

- `print()` puts a line together and gives it to `fwrite` and `fputc` under one lock; the C library decides when it is written: 144 writes of 4 KB for 589 KB to a file, where CPython 3.14 takes 5.
- `fflush` stands in about forty places: before a report, at the end, before `_Exit`, before a call of a C function that may print (`ffi.cpp`).

## The stream

A unit of the core (`core_output.cpp`, mini-C++, `snakehead/core/output.hpp`): two streams, standard output and standard error, each with a buffer of static storage. Nothing is allocated, so a fatal error's path can use it.

- **What the core does**: the buffer and the rules of when it is written. **What it asks for** is one upcall, `snk_rt_output(which, bytes, size)`, which says how many bytes went out, which error it met, and whether the rest may go out later: `write(2)`, `WriteFile`,
  node's `fs.writeSync` or a browser's output, or a board's `write()`. It does not see the lock, a sink or a thread. `tests/system/host.c` is such a host in C, whose answers are errors and short writes.
- **The layer above** (`text.cpp`) has the upcall, each stream's lock, a host's line sink, the ends of lines on Windows, and the exceptions.
- **Sizes**: 128 KB, CPython's, by the measurement below. A text that is larger than the buffer is not copied: the buffer goes out, then the text. Standard error has 1 KB, which only puts the pieces of one text together. On a microcontroller both have 128 bytes and on
  WebAssembly 1 KB: there each text goes out at its end, since a board may be switched off and a page has no end.

| | Rule | From |
|---|---|---|
| Standard output on a terminal | written at the end of a text with a `\n` or a `\r` in it, all of it | CPython (`isatty()`, `TextIOWrapper.write`) |
| Otherwise | written when the buffer is full | CPython |
| Standard error | written at each newline, and after a text without one | CPython has it by line in every case (since 3.9). *After a text without one* is ours, as today: a progress line written with `end=""` needs it. A row of differences.md |
| `print(flush=True)`, `sys.stdout.flush()` | written at once | CPython |
| `PYTHONUNBUFFERED` | not read, as today | |
| One line | one copy into the buffer under the stream's lock, so the lines of threads stay whole | today's; CPython's `print` writes each piece by itself |
| A text larger than the buffer | what is there first, then the text itself | CPython (`_bufferedwriter_write` writes full blocks from the caller's memory) |
| `EINTR` | tried again; a signal's handler runs at the next safe point | CPython (PEP 475) |
| A short write | the rest is tried again | CPython (`_bufferedwriter_flush_unlocked`) |
| `EAGAIN` (a descriptor that does not block) | what is left stays in the buffer, then as much of the text as fits; the rest is lost, and the error is kept, as any other | CPython (`BlockingIOError`) |
| Any other error | what is kept is lost with it | ours, as before: CPython keeps it and fails again at the end, which status 120 says here too |
| Ctrl+C in a write that waits | what waits is given up, and what is printed before the safe point that raises `KeyboardInterrupt` | CPython raises inside `print()`; if the rest were kept, the program's end would wait for the reader again |
| `reconfigure(line_buffering=...)` | for `print()` too; standard error goes out at once in any case | CPython |
| A thread that waits in a write | is counted as blocked, so that no stop waits for it | CPython releases its global lock there |
| A thread that waits for the stream's lock | is counted as blocked too: the lock is held while another waits in its write, for as long as a pipe's reader likes | ours |
| Two threads, one to each stream | each stream has its lock, so one that waits for standard output's reader holds up none that writes to standard error | CPython (each buffer has its lock) |
| The lock taken twice by one thread (a signal's handler that prints) | cannot happen: no code of the program runs under the lock | PyPy's and CPython's buffers must test for it |

The last column was read in the C sources of CPython 3.14.0 (`Modules/_io/bufferedio.c`, `textio.c`, `create_stdio` and `flush_std_files` in `Python/pylifecycle.c`) and in PyPy 7.3.20's `pypy/module/_io/interp_bufferedio.py`, and tried with CPython. No code comes from either.
PyPy's buffer follows CPython's rule for rule: the lock, a short write, a signal, `EAGAIN`. What it does otherwise is no model here: at the end it flushes every open file and drops their errors, and a text as large as the buffer is copied, where CPython writes it directly.
CPython's own buffer is as large as the one chosen below, 128 KB in 3.14. Before it, its text layer collects 8 KB; there is no such layer here. At the end CPython waits one second for a buffer's lock and
then aborts, for a daemon thread that has it; there are no daemon threads here.

**The buffer's size**, a release build by clang 18 on Linux, the least time in ms (lines: 1,000,000 of `print("line", i)`, 25 runs; text: 600 MB in lines of 200 characters, 8 runs). The times of one row vary by a fifth, those of the pipe more:

| | stdio, before | 8 KB | 32 KB | 128 KB |
|---|---|---|---|---|
| lines to a pipe | 71 | 65 | 66 | 67 |
| text to a file | 995 | 1193 | 1031 | 808 |
| text to a pipe | 605 | 1000 | 623 | 526 |

The smallest within 5% of the best in every row is 128 KB. A line takes 15% fewer instructions than before (533 for 624, callgrind), as it is put into the buffer with its newline in one step. The rule of `poll()` and `PIPE_BUF` is in these times.

## When it is flushed

- At the program's end, after `atexit` functions and before the host gets its result.
- Before a report on standard error, so that what was printed comes first, as today.
- Before `_Exit`, a fork, and a child process.
- At the exit of a host's process, by a function given to `atexit` at the first write; what is printed after that goes out at once.
- At a fatal error: without waiting for the lock, which a thread that waits in its write may have for ever, and without allocating. Where the lock is taken, the buffer goes out beside it (`snk_output_rescue`). The buffer has two counters: `ready`, how many bytes are complete, stored with release after they are copied, and `gone`, how many
  of them a write has taken, stored before the write begins. The rescue loads `ready` with acquire and writes what lies between the two, after taking it by an exchange of `gone`. So it never reads a byte that is not written yet. What another thread is
  writing out at that moment counts as gone: it is not written twice, and is lost only if the process ends before that write is through. The normal path sets both back to 0 only when nothing is left; a rescue that meets this may write a piece twice or
  lose one, but reads inside the buffer alone, whose storage never moves.

**C code that prints with its own `printf`** has another buffer, where it shared the C library's before. The order between the two holds only where one is flushed first, as with CPython; docs/hosts.md says so. Nothing is flushed before a call of a C function: a program that
prints what each of a million calls gives would make a million writes.

## Errors of a write

As the branch for files and the system has them, unchanged; the stream only gives the error's number instead of `ferror` and `errno`:

- `print()` itself cannot raise: a function that only prints stays `noraise` for the compiler. The first error is kept (`note_output`) and raised at the next safe point, as an interrupt is, or by `sys.stdout.flush()` and `write()`;
- what is still kept at the program's end gives CPython's text, `Exception ignored while flushing sys.stdout:`, and status 120 (`finish_output`);
- after an error the stream is written again, as CPython's.
- `SIGPIPE` is ignored in a stand-alone program, so a closed pipe is a `BrokenPipeError`.

## Beside `os` and `io`

What the branch for files (read at e695b0527; `print(flush=True)` calls `flush_printed` since b8f753246) has, and what becomes of it:

| There now | With the stream |
|---|---|
| `write_output`, `flush_output` (`bytes.cpp`): `stdlib/io.py` calls them and gets 0 or minus the error's number | the same from outside |
| `note_output`, `take_output_error`, `output_lost`, the interrupt's bit `interrupt_output`, `finish_output` | kept; the error's number comes from the stream's result, not from `errno` and `ferror` |
| `write_raw`: on Windows it flushes, sets the descriptor to binary, writes, flushes and sets it back | a mark on the call: the bytes go in without `\n` made `\r\n`. No flush, and no moment in which another thread's `print()` would meet the other mode |
| `flush_stream`: `fflush`, outside `output_lock` | under the stream's lock, as the buffer is ours |
| `set_stand_alone`: `SIGPIPE` ignored, a closed descriptor 1 or 2 opened on the null device | kept |
| `main_status` and the VM: flush standard output, `fwrite` the report to standard error | step 2: the report through the stream |
| `sys.stdout` is a `TextIOWrapper` that keeps nothing back and gives each text to `write_output` | nothing to do: `print()` and `sys.stdout.write()` meet in one buffer, in order |
| `os._exit()`: what is in the buffer is lost | the same, as in CPython |

The generated C++ names no stream: it calls `print`, `print_stderr`, `print_with` or `print_stderr_with`. So it does not change.

**What the stream has to keep:**

- `os.write(1, ...)` and a file opened on descriptor 1 write past the buffer, as in CPython. So the stream writes to descriptor 1 itself, and `sys.stdout.flush()` before them is enough to keep the order.
- After `os.close(1)` a write or a flush gives `EBADF`, and nothing worse.
- Files left open are flushed by an `atexit` function, after `finish_output`; one on descriptor 1 writes its bytes there, last.
- `print()` counts as blocked while it writes, as `write_output` and `flush_output` did. Before, a `print()` that waited for a full pipe held up the other threads' collections (`tests/io/blocked_print.py`). The compiler knows it (`waits`, `builtin_facts.ml`), so what the
  caller holds is in roots.

**What is better than before:**

- *WebAssembly.* `fs.writeSync` may write a part, and throws where the pipe is full or closed. The count was not looked at, so a part of a long output could be lost, and an error was no `OSError`. Now the rest is written, a full pipe is waited for, and an error is kept.
- *Ctrl+C in a `print()` that waits* raises `KeyboardInterrupt` at once (`tests/io/interrupted_print.py`). Before, the program went on waiting until a second Ctrl+C ended it. While the program's end waits, CPython's line and status 120.

`tests/io_test.py` holds the closed, full and broken outputs, for compiled programs and the VM.

**Settled with the files' side:**

1. A write that waits for a pipe ends by Ctrl+C with `KeyboardInterrupt`, in files and in `print()` by one rule. For what is no file on a disk: `poll()` for `POLLOUT`, then at most `PIPE_BUF` bytes in one `write()`. A larger one would be ended by the signal
   too, with the count of what it wrote (tried on Linux), but not by a signal that comes just before it starts to wait. Two things to keep: a write ended after some bytes gives their count and no error, so the loop asks for signals before it
   writes the rest; and a descriptor with `O_NONBLOCK` gets no `poll()`, or its `EAGAIN` would become a wait. A `poll()` of `print()`'s is never for more
   than 100 ms, so that a Ctrl+C that comes just before it is seen too.
2. `reconfigure(line_buffering=...)` changes what `print()` does (`output_lines`, `bytes.hpp`; `tests/io/line_buffering.py`).
3. `tests/io/output_order.py`: the order of `print()`, `sys.stdout.write()`, `sys.stdout.buffer.write()` and, after a flush, `os.write(1, ...)`, to a file and to a pipe. It passed on the code before the change.

## Hosts

A line sink is told the stream as `snakehead::Stream::out` or `err` (`set_stream_sink`). `set_line_sink`, with a `std::FILE*`, stays, in a header of its own, `snakehead/stdio.hpp`, which `str.hpp` still includes, so that hosts build unchanged. Traces take a path
or a write function, and a `FILE*` through the same header (not built).

## Windows

Two behaviours of the C library's text mode stay, and `tests/output_test.py` held them before the change: `\n` is written as `\r\n`, to files and pipes too, and a console shows UTF-8 as its code page says. The layer puts the `\r` in as the text goes into the buffer, so bytes and
text may be mixed there; it writes with `WriteFile` to the descriptor's handle, past the C library's mode. `WriteConsoleW` is not part of this work, and a write that waits is not ended by Ctrl+C, as a file's is not.

## Numbers and texts without `snprintf`

*Built, but for one call in the boards' own code (`runtime/mcu/bare`).* None of the sixty calls wrote a float: they put messages together of texts, ints, hexadecimal digits and addresses. The core writes such a message into an array of a fixed
size (`snakehead/core/message.hpp`), with no allocation and no lock, as a fatal error's path needs; `runtime/src/message.hpp` is a call with the parts one after another. What differs from `snprintf`:

- a message that does not fit is cut between two characters, not inside one;
- a position is a number of 64 bits on every target (`%lu` has 32 on Windows);
- the address in an object's `repr()` is `0x...` everywhere, on Windows with CPython's digits: the C library there writes no `0x`.

The core's functions are never inlined: put into each message's place by the link, they made a program 11 KB larger, now 3 (1.1%). A board's program is 0.7 KB smaller. newlib's `printf` stays in it until the steps before are done.

## Steps

1. The stream under `print()` and what `sys.stdout.buffer` writes to. *Built.*
2. Reports, fatal errors and the pauses' table (`SNAKEHEAD_PAUSE_REPORT`) on it; the host trace, and what `report.cpp` reads of a source map and a symboliser, by descriptor (`runtime/src/files.hpp`). *Built.*
3. No `snprintf`. *Built.*
4. A test that `runtime/src`, `runtime/include` and the generated C++ have no `<cstdio>`, `<iostream>`, `<sstream>`, `<fstream>`, `printf` or `FILE` outside a list of exceptions, which is meant to be empty but for the header for hosts.
   *Built*: `tests/no_stdio_test.py`. On the list still: the mini collector's reports, the JIT's figures, and `shvm`'s own reads (the REPL's standard input, the image's file).

**Measured before and after each**: 1,000,000 short lines to a file and to a pipe, the start of a program, and the size of one that prints a line: dynamic, static, and for a board. A step that is slower says so and why.

**Step 1's sizes**, a release build of `print("hello")`: dynamic 5,331 KB before and 5,388 now; for a GBA 160.3 KB of code before and 152.4 now. What is left of newlib's `printf` there is the mini collector's one message of the memory it had (`gc/mini.cpp`); with
it written by `snakehead/core/message.hpp` the boards need no C library's stdio at all.
