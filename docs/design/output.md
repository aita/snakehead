# The runtime's output, without stdio

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed; step 3 is built.** `print()`, reports, traces and fatal errors go through one small stream of the runtime's own, with its own buffer, and no longer through C's `FILE`. The runtime and the generated C++ then
need neither `<cstdio>` nor `<iostream>`. (The files of a program, `stdlib/io.py`, have buffers of their own over descriptors already.)

## Today

- `print()` puts a line together and gives it to `fwrite` and `fputc` under one lock; the C library decides when it is written: 144 writes of 4 KB for 589 KB to a file, where CPython 3.14 takes 5.
- `fflush` stands in about forty places: before a report, at the end, before `_Exit`, before a call of a C function that may print (`ffi.cpp`).
- In 0.3 an error of a write is lost: with standard output on a full disk a program ends with status 0 and says nothing. The branch for files and the system mends that (below).

## The stream

A unit of the core (`core_output.cpp`, mini-C++): two streams, standard output and standard error, each with a buffer of static storage. Nothing is allocated, so a crash's path can use it.

- **What the core does**: the buffer and the rules of when it is written. **What it asks for** is one upcall, `snk_rt_output(which, bytes, size)`, which says how many bytes went out or which error it met: `write(2)`, `WriteFile`,
  Emscripten's `snakehead_write_bytes`, or the board's or console's own function. It does not see the lock, a sink or a thread.
- **The layer above** (`text.cpp`) keeps the lock, a host's line sink, and the exceptions.
- **Sizes**: of 8, 32 and 128 KB (CPython's) the smallest whose time is within 5% of the best, to a file and to a pipe; 512 bytes on a microcontroller. A text that is larger than the buffer is not copied: the buffer goes out, then the text.

| | Rule | From |
|---|---|---|
| Standard output on a terminal | written at each newline | CPython (`create_stdio`: line buffering where `isatty()`) |
| Otherwise | written when the buffer is full | CPython |
| Standard error | written at each newline, and after a text without one | CPython has it by line in every case (since 3.9). *After a text without one* is ours, as today: a progress line written with `end=""` needs it. A row of differences.md |
| `print(flush=True)`, `sys.stdout.flush()` | written at once | CPython |
| `PYTHONUNBUFFERED` | not read, as today | |
| One line | one copy into the buffer under one lock, so the lines of threads stay whole | today's; CPython's `print` writes each piece by itself |
| A text larger than the buffer | what is there first, then the text itself | CPython (`_bufferedwriter_write` writes full blocks from the caller's memory) |
| `EINTR` | tried again; a signal's handler runs at the next safe point | CPython (PEP 475) |
| A short write | the rest is tried again | CPython (`_bufferedwriter_flush_unlocked`) |
| `EAGAIN` (a descriptor that does not block) | what is left stays in the buffer; when that is full, the text is lost and the error kept, as any other | CPython (`BlockingIOError`) |
| A thread that waits in a write | is counted as blocked, so that no stop waits for it | CPython releases its global lock there |
| A thread that waits for the stream's lock | is counted as blocked too: the lock is held while another waits in its write, for as long as a pipe's reader likes | ours |
| The lock taken twice by one thread (a signal's handler that prints) | cannot happen: no code of the program runs under the lock | PyPy's and CPython's buffers must test for it |

PyPy's sources have not been read for this text yet; its lock and flush rules are compared before the code, and the table then says what came from there.

## When it is flushed

- At the program's end, after `atexit` functions and before the host gets its result.
- Before a report on standard error, so that what was printed comes first, as today.
- Before `_Exit`, a fork, and a child process.
- In a crash (a signal, a fatal error under the lock): without the lock and without allocating. The buffer has two counters: `ready`, how many bytes are complete, stored with release after they are copied, and `gone`, how many
  of them a write has taken, stored before the write begins. The crash's path loads `ready` with acquire and writes what lies between the two, after taking it by an exchange of `gone`. So it never reads a byte that is not written yet. What another thread is
  writing out at that moment counts as gone: it is not written twice, and is lost only if the process ends before that write is through. The normal path sets both back to 0 only when nothing is left; a crash's path that meets this may write a piece twice or
  lose one, but reads inside the buffer alone, whose storage never moves.
- Before a call of a C function (`ffi`), as today: that is one test of an empty buffer.

**C code that prints with its own `printf`** has another buffer. The order between the two holds only where one is flushed first, as with CPython; docs/hosts.md and differences.md say so.

## Errors of a write

As the branch for files and the system has them, unchanged; the stream only gives the error's number instead of `ferror` and `errno`:

- `print()` itself cannot raise: a function that only prints stays `noraise` for the compiler. The first error is kept (`note_output`) and raised at the next safe point, as an interrupt is, or by `sys.stdout.flush()` and `write()`;
- what is still kept at the program's end gives CPython's text, `Exception ignored while flushing sys.stdout:`, and status 120 (`finish_output`);
- after an error the stream is written again, as CPython's.
- `SIGPIPE` is ignored in a stand-alone program, so a closed pipe is a `BrokenPipeError`.

## Beside `os` and `io`

- `os.write(1, ...)` and a file opened on descriptor 1 write past the buffer, as in CPython. So the stream writes to descriptor 1 itself, and `sys.stdout.flush()` before them is enough to keep the order.
- After `os.close(1)` a write or a flush gives `EBADF`, and nothing worse.
- A program that starts with descriptor 1 or 2 closed has them opened on the null device (`set_stand_alone`), so that no file of the program gets the number. That stays.
- Files left open are flushed by an `atexit` function, after `finish_output`; one on descriptor 1 writes its bytes there, last.
- `print()` counts as blocked while it writes, as `write_output` and `flush_output` do already: today a `print()` that waits for a full pipe holds up the other threads' collections.

`tests/io_test.py` holds the closed, full and broken outputs, for compiled programs and the VM.

## Hosts

`LineSink` takes a `std::FILE*` to say which stream. The new form takes `snakehead::Stream::out` or `err`; the present one stays as an overload in a header, which needs `<cstdio>` only where a host includes it. Traces take a path or a
write function, and a `FILE*` through the same header.

## Windows

Two behaviours of today's text mode have to stay, and `tests/output_test.py` holds them before the change: `\n` is written as `\r\n`, to files and pipes too, and a console shows UTF-8 as its code page says. The layer's write function does the first in pieces through a small
buffer; `WriteConsoleW` is not part of this work.

## Numbers and texts without `snprintf`

*Built, but for the tables of a board's own code (`runtime/mcu/bare`).* None of the sixty calls wrote a float: they put messages together of texts, ints, hexadecimal digits and addresses. The core writes such a message into an array of a fixed
size (`snakehead/core/message.hpp`), with no allocation and no lock, as a fatal error's path needs; `runtime/src/message.hpp` is a call with the parts one after another. What differs from `snprintf`:

- a message that does not fit is cut between two characters, not inside one;
- a position is a number of 64 bits on every target (`%lu` has 32 on Windows);
- the address in an object's `repr()` is `0x...` everywhere, on Windows with CPython's digits: the C library there writes no `0x`.

The core's functions are never inlined: put into each message's place by the link, they made a program 11 KB larger, now 3 (1.1%). A board's program is 0.7 KB smaller. newlib's `printf` stays in it until the steps before are done.

## Steps

1. The stream under `print()` and what `sys.stdout.buffer` writes to.
2. Reports, traces and fatal errors on it.
3. No `snprintf`.
4. A test that `runtime/src`, `runtime/include` and the generated C++ have no `<cstdio>`, `<iostream>`, `<sstream>`, `<fstream>`, `printf` or `FILE` outside a list of exceptions, which is meant to be empty but for the header for hosts.

**Measured before and after each**: 1,000,000 short lines to a file and to a pipe, the start of a program, and the size of one that prints a line: dynamic, static, and for a board. A step that is slower says so and why.

The work starts from 0.3 with that branch in it. The seam to `stdlib/io.py` stays as it is: `write_output` and `flush_output`, whose insides change.
