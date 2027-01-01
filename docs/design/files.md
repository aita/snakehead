# Files and the operating system

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-25). What stays out is in section 11, and what a program sees is in
[stdlib.md](../stdlib.md). **[Decided]** marks a decision.

Goal: an ordinary command-line tool, written for CPython 3.14, compiles and behaves the same on
Linux, macOS and Windows: `open()`, `input()`, `io`, `os`, `os.path`, `pathlib`, `glob`, the basic
parts of `shutil` and `tempfile`, and the rest of `sys`.

## 1. The layers

```
open(), input(), sys.stdin          the compiler: names of the modules below
pathlib, glob, shutil, tempfile     stdlib/*.py, over os
os, os.path (posixpath, ntpath)     stdlib/*.py, over snakehead_system
io (text, buffered, raw, memory)    stdlib/*.py, over snakehead_system
snakehead_system                    stdlib/snakehead_system_build.py: a cffi build file (snakehead.ffi)
the C library, Win32
```

- **The modules are Snakehead**, typed, by the rules of [stdlib.md](../stdlib.md). None of them is
  C++ of the runtime's.
- **`snakehead_system` is the only layer that calls the system.** Its build file holds one `cdef` for every
  system and, as `set_source`'s C code, a function of a few lines per call, with `#ifdef _WIN32`
  inside. Two reasons for C there and not bare `lib.read(...)` calls: what differs between systems
  (the size of `struct stat`, `errno` being a macro, `O_*` values) is the C compiler's to know; and
  a function gives its error with its result, so nothing can change `errno` between the two. A
  result below zero is an error: `-errno`, or `-(0x10000 + GetLastError())` for a Win32 call, which
  is how `os` and `open()` differ under CPython (`[WinError 2]` against `[Errno 2]`).
- **What this asks of `snakehead.ffi`**: the standard library has build files of its own, found
  beside its modules, not named in `snakehead.toml`; the C unit is compiled with `_GNU_SOURCE`, as
  `Python.h` compiles cffi's; and `ffi.gc(cdata, lib.f)`, cffi's own function (section 4).
- **What must be the runtime's**: the fields of `OSError` and the choice of its subclass by errno
  (section 7); the codecs, which it has (section 5); the standard output `print()` writes to.

Measured with a trial of the text layer over `ffi` (100 MB, 1 980 227 lines, `for line in f`, clang
18, release, one cloud machine): 0.37 to 0.39 s; CPython 3.14.6: 0.35 s.

## 2. The system's conventions

- **Paths.** POSIX: a str is encoded in UTF-8 with `surrogateescape`, so that a name that is not
  UTF-8 comes back as it was (the runtime's codecs gain that handler). Windows: the wide functions
  only, from UTF-16 with lone surrogates kept. A NUL in a path is CPython's ValueError `embedded
  null character`.
- **Long paths on Windows** are CPython's: no `\\?\` is added; the executable's manifest says
  `longPathAware`, as `python.exe`'s does, and the system's setting decides (built with
  MSVC; clang's executables on Windows have no manifest yet).
- **Descriptors** are ints on every system (`fileno()`), on Windows the C runtime's, opened in binary
  mode and not inherited (PEP 446). `errno` texts are the C library's `strerror`, Win32's
  `FormatMessageW`, as CPython's.
- **EINTR** (PEP 475). The C function gives `-EINTR` back; the module looks for a waiting
  Ctrl+C (`snakehead::check_signals`: the functions of `stdlib/` have no safe points), which raises
  KeyboardInterrupt, and calls again. For a blocked `input()` to end at the first Ctrl+C, as
  CPython's does, a read of a pipe or a terminal waits in `poll()` first, which a signal ends though
  the SIGINT handler asks for `SA_RESTART`. After every read that waited it looks again.

## 3. Buffering

The classes are CPython's: `FileIO`, `BufferedReader`, `BufferedWriter`, `BufferedRandom`,
`TextIOWrapper`, `BytesIO`, `StringIO`, under `IOBase`, `RawIOBase`, `BufferedIOBase` and
`TextIOBase`. Buffers are 3.14's size (128 KiB; a text layer decodes 8 KiB at a time, which an
error's position shows), a terminal is line-buffered, and `buffering=` means what it does there.
Reads larger than the buffer go straight to the result, and `readinto()` of 16 KiB or more to the
bytearray, by one copy from the thread's own buffer.

A reader's bytes ahead are a `bytes` of its own, whose slices are its lines. A `BufferedRandom` has **one
buffer for both**, in the record (`random_*` of `snakehead_system_build.py`), as CPython's C has: a write
into what was read ahead changes it there, a seek inside it is a move without a call of the system, and what
is written back is one range. Records changed in place cost no read of the buffer each (20,000 of 8 bytes: 0.37 s
before, 0.002 s so). What CPython leaves to see of its buffer is the same to the byte, in a file opened to
append too (`tests/cases/io_mixed.py`: random operations with buffers of several sizes); but a
`BufferedReader` takes all of a `read()` larger than its buffer from the system, where CPython leaves the part past a
multiple of the buffer to the buffer, so that the next `read1()` or `peek()` may find another number of bytes.

The bytes a writer has not written are in **C memory**, in the record of section 4, not in a
Snakehead object: a finalizer may not read another object of the heap. A text writer encodes into
that buffer at each `write()` and holds nothing itself.

`print(file=f)` writes to any text file. `sys.stdout` and `sys.stderr` are `TextIOWrapper`s whose
bytes go through the runtime's output, so `print()`, `sys.stdout.write()` and
`sys.stdout.buffer.write()` keep their order, and a host's line sink still sees every line.

## 4. When an unclosed file is closed

CPython closes a file at its last reference. Here nothing counts references, so:

1. **`with` and `close()`**: at once, as there.
2. **A file the program never names** (`open(p).read()`, `open(p, "w").write(s)`, `for line in
   open(p)`): the compiler closes it when the statement (the loop) is done with it, as it already
   closes the generator of `for x in gen()`. This is CPython's moment too.
3. **Any other** (`f = open(p)` with no `close()`): by a finalizer at the collection that finds it,
   and all that are left at the program's end, however it ends short of a crash. The record is C's
   (descriptor, unwritten bytes, links to the other open files), given to `ffi.gc`, so its finalizer
   writes the bytes and closes the descriptor without touching the heap. Until then the object must be
   reachable while its name is: a local whose type may hold one (a class with such a cdata, or with a
   field, a base or a subclass that has) keeps its slot in the shadow stack until the function returns,
   where other locals are let go after their last use (`Lower.Shadow.note_finalized`).
   The file of `gzip`, `bz2`, `lzma` or `compression.zstd` is Snakehead's own object over another file, and has no
   finalizer: one that writes and is never closed leaves a stream without its end, which CPython writes.

What differs in case 3 goes into differences.md: another reader may see the file short until then,
Windows refuses to delete it, and an error of that last write is lost (CPython prints it as
ignored). An `open()` that finds many descriptors in use asks for a collection at the program's next
safe point, so that a loop that drops its files does not run out of them. Where `open()` is used outside `with` and case 2 does not apply, the compiler gives a
`cpython-may-diff` warning, unless the function calls `close()` on that local or gives it to something
else. That is a test on the syntax tree, so it is cheap (`Syntax.Implicit_import.find_unclosed`).

**[Decided] case 2**, as written: `open(p).read()` is the commonest form in short
scripts, and without it a script that writes a file and reads it back in the next line goes wrong.

How it is judged: by the expression alone, with no escape analysis. A file is unnamed where the call of
`open()` (or `Path.open()`) is itself what a method is called on, what a loop, a comprehension or a
built-in iterates, `next()`'s argument, or a statement of its own. The checker then calls the method's
twin in `io` (`_snk_then_close_read`...), which closes the file by any way out; a loop left early closes
its generator, which does the same. Everything else (assigned, returned, stored, captured, an argument
of a function) is case 3. `open(p, "w").write(f(x))` as a statement closes the file when `f(x)` raises
too; inside a larger expression, or on a `Path.open()`, such a file is case 3's
(`tests/cases/io_unnamed.py`).

## 5. Text

The text layer uses the runtime's codecs, through `bytes.decode` and `str.encode`: utf-8, latin-1
and ascii. utf-8-sig is utf-8 with its mark dropped or written, in the module. `errors=` takes the
handlers the runtime has ([builtins.md](../builtins.md)). Between two chunks the bytes of a character cut
in two are kept (three at most), so no codec needs a state of its own. `newline=` is CPython's in
its five values. `tell()` gives the byte position of the next character, CPython's number for these
codecs, and an opaque one where CPython's is.

**[Decided] The default encoding is UTF-8.** CPython 3.14 takes the locale's: UTF-8 nearly everywhere but on
Windows, where it is the ANSI code page; 3.15 takes UTF-8 (PEP 686). Here UTF-8 on every
system, which is CPython 3.14 under `-X utf8`, with a line in differences.md. The other choice, the
code page, needs codecs (cp1252, cp932...) that the runtime does not have.

## 6. Threads and jobs

A file belongs to the heap that made it: it is not sent to a job, as today's rules say of any
object that is not sendable. In a program with threads two locks keep an operation whole, each taken by a
try first, so that a wait (a `Blocked` region) is announced only where another thread has it:

- the record's, held by each operation on the bytes a `BufferedWriter` has not written: no `write()` is lost
  or mixed with another's within a call that fits the buffer;
- the object's, for what reads (`IOBase._enter`, on two fields of the object: `threading::claim` of
  `threads.hpp`), of a `BufferedReader`, a `BufferedRandom` and a `TextIOWrapper`: each line or piece goes to
  one thread, whole. CPython locks the slow part of its buffered layer alone, and may cut a line there or give it twice;
  its text layer has the GIL.

`close()` takes both: what a `write()` of another thread took is written with it, under one lock, and an operation
that comes after it is a `ValueError` (`tests/expect/threads/files_closed.py`). An unbuffered `FileIO` has no lock of
its own, as CPython's.

A Ctrl+C ends a read or a write that waits for a pipe or a terminal: `poll()` first, which no handler restarts, then what
it promises room for, `PIPE_BUF` bytes at a time (Windows' writes wait it out). One that cuts the program's wait for its
threads at the end short leaves files written and temporary ones removed (`snakehead_when_cut_short`), but for a
file a thread is writing to at that moment.

A line or a piece that is there already is taken by a few statements that raise nothing (`_claim_now`), without
a `try`: about a tenth of a line's time. A build without threads has neither lock. An operation that a signal's
handler begins inside another of the same file and thread is a `RuntimeError`, as CPython's.
A call of the system that may wait (`Semantic.Ffi.waiting`) is a `Blocked` region, with what it reads in a frame:
the other threads' collections go on while one waits for a pipe (`tests/cases/threads_files.py`). The list of open files is under a lock of `snakehead_system`'s, since finalizers of two
heaps may run at once. A blocking call holds no lock of the runtime's.

## 7. Errors

`OSError` gets `errno`, `strerror`, `filename`, `filename2` and, on Windows, `winerror`; made with
two arguments or more it is the subclass of its errno (`OSError(2, "...")` is a
`FileNotFoundError`), and its text is CPython's (`[Errno 2] No such file or directory: 'x'`). This is
the runtime's: the classes are, and code that opens no file may use them. The `errno` module is the
constants, from `snakehead_system`.

`io.UnsupportedOperation` derives from OSError and ValueError; a class here has one base, so it
derives from OSError alone, and `except ValueError` does not catch it (differences.md).

**The process's signals.** A stand-alone program ignores SIGPIPE from its start, as CPython does, so that a
write to a pipe nobody reads is a BrokenPipeError (`snakehead::set_stand_alone`). In a host's process the
signal is the host's: one that gives its scripts files and lets them write to pipes ignores it itself,
or such a write ends the process.

A traceback names the line that called `open()`, then the lines of `stdlib/`, as for the other
modules written in Snakehead.

## 8. Types

`open()` has typeshed's overloads: the literal of the mode, and `buffering=0`, choose the class.

| mode | type |
|---|---|
| text (`"r"`, `"w"`, `"a+"`...; none) | `TextIOWrapper` |
| binary, `buffering=0` | `FileIO` |
| `"rb"` | `BufferedReader` |
| `"wb"`, `"ab"`, `"xb"` | `BufferedWriter` |
| binary with `+` | `BufferedRandom` |

- A mode that is not a literal has typeshed's type `IO[Any]`. In typed code it is an error that says
  so and what to write (an `if` with two literal modes, or a parameter of a `Literal` type); in
  dynamic code any str goes, and the result is an Any (`io.open_dynamic`). What dynamic code can do with
  such a file is what it can do with any object of a class: on the C++ path its methods do not run on an
  Any yet, nor does `with` take one. With a literal mode the file has its class there too.
- `typing.TextIO` and `IO[str]` are `TextIOBase`; `BinaryIO` and `IO[bytes]` are `IOBase` with the
  methods of bytes. A function so annotated takes a file, a `StringIO` or `BytesIO`, or `sys.stdin`.
- A path is a `str` or an `os.PathLike[str]`; `open()` also takes a descriptor. Paths of `bytes` are
  left out.

**What this asked of the language**, all built: overloads whose
results are different classes; an iterator class (`next(f)`; `iter(f)` is a generator over `f`, not `f` itself as in CPython); `os.PathLike`, with
`__fspath__`; `sys.stdin`, `sys.stdout` and `sys.stderr` as values; class methods, for `Path.cwd()` and
`Path.home()`.

## 9. Which builds have files

**[Decided]** One key of `snakehead.toml`, `files = true | false` in `[build]`.

- Not given, it is True for a program with a generated `main`, and False for one that runs under a
  host (`main` or `runner` in `[host]`).
- False is a compile error at the import or the call, with its hint; a host that wants its
  scripts to have files says `files=True`, and a sandboxed program says `files=False`.
- It covers `open()`, `input()` and every module of section 1. It is no sandbox by itself: a program
  may still name C functions through `snakehead.ffi`, so a build that must be closed also names no
  `build-files` in `[ffi]`.

The other choices: a command-line option (easy to forget, and not kept with the project), or taking
it from whether a host API is imported (a tool with one C++ helper would lose its files).

**WebAssembly.** **[Decided]** The build is for node. A program that reaches `snakehead_system` is linked with
Emscripten's `NODERAWFS`, which gives node's own file system to the C library; one that does not is
linked as today. In a browser such a program stops at its start with Emscripten's message, not at a
later `open()`. `os` functions that node lacks raise OSError (ENOSYS).

**The register VM.** The VM on a desktop has `snakehead_system`'s C unit linked in and calls its functions by
name; the few operations of cdata that `io` and `os` use become natives. A program's own cffi modules
stay errors there. The VM for microcontrollers has none of it: the compile error says so.

## 10. Dynamic code

Dynamic code gets the same functions and classes through the member tables, so `open(p, mode)`
gives an Any (section 8 says what works on it today). The dynamic modules of `stdlib/` (json, shlex, pprint)
that take a file only call `read()` or `write()`, which these classes have.

## 11. What stays out

In 0.3: codecs other than section 5's; `bytes` paths; `opener=`; `memoryview` and `readinto()` of
anything but a bytearray; `dir_fd=` and `follow_symlinks=` where the first version does not need
them; processes in `os` (`fork`, `exec*`, `system`, `popen`;
[subprocess.md](subprocess.md) is apart), users and permissions beyond `chmod`,
extended attributes; archives and `copystat`'s flags in `shutil`;
`SpooledTemporaryFile`; `mmap`, `select`, `fcntl`; subclasses of the `io` classes that replace the
raw layer. Each is a compile error that names it.

## 12. The steps

| Step | What | State |
|---|---|---|
| 1 | `snakehead_system`, `OSError`'s fields, `FileIO`, the buffered classes, `BytesIO`, `open()` in binary | in |
| 2 | `TextIOWrapper`, `StringIO`, `input()`, `sys.stdin`, `stdout` and `stderr`, `print(file=)` | in |
| 3 | `os`, `os.path`, `errno`, the rest of `sys` | in |
| 4 | `pathlib` | in |
| 5 | `fnmatch`, `glob`, `shutil`, `tempfile` | in |

Each step: cases against CPython on the C++ path and in the VM, CPython's own tests of the module
(`tests/cpython_lib_test.py`; not those of `io`, `os`, `sys`, `errno`, `stat` and `tempfile`), and a benchmark against CPython.
