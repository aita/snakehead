# subprocess

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md). **Status: proposed; nothing is
built.** It stands on [files.md](files.md): the same C unit, the same errors, the same builds.

Goal: a program that runs other programs, written for CPython 3.14, compiles and behaves the same on Linux, macOS and
Windows: `run`, `call`, `check_call`, `check_output`, `getoutput`, `getstatusoutput`, `list2cmdline`, `Popen` with its
methods, `CompletedProcess`, the three exceptions and the constants. `stdlib/subprocess.py` is CPython's, typed; what
starts a child, waits for it and moves the bytes is C in `snakehead_system_build.py`.

## 1. Types

`Popen` and `CompletedProcess` are generic over `str` or `bytes`, chosen by `text=`, `encoding=`, `errors=` and
`universal_newlines=`, as typeshed's overloads say. The functions (`run` and those on it) are overloads, which there are.
A class parameter constrained to `(str, bytes)` is on its way into 0.3. What is missing is a **constructor whose arguments
choose the type parameter**: overloads of `__init__`, each with its own `self: Popen[str]`, are not there for methods'
overloads either. A hook for `stdlib/` alone is smaller and gives the same types: `_snk_new_Popen`, an overloaded
function that a call of `Popen(...)` means, beside the `_snk_method_NAME` there is.

`text=` that is no constant is an error of the compiler, as the mode of `open()`. `args` is a `str`, an `os.PathLike[str]`
or a `list[str]`; `env` a `dict[str, str]`; `stdin`, `stdout` and `stderr` are `PIPE`, `DEVNULL`, `STDOUT`, a descriptor or a
file object, whose `fileno()` is asked (a union of int, the file classes and None).

## 2. Starting a child

**POSIX.** One C function, `child_start`, given everything as bytes made before it: the arguments, the environment, the
candidates of the path, the descriptors. It forks and, in the child, calls only what is safe after a fork of a
program with threads: no allocation, no lock, nothing of the runtime's.

- `vfork()` on Linux with the signals blocked, `fork()` elsewhere, as CPython's `_posixsubprocess`: a fork's cost
  grows with the parent's heap.
- The child moves its descriptors to 0, 1 and 2, closes the others (`close_range`, else the list of `/dev/fd`, else each up to
  the limit) but `pass_fds`, sets `cwd`, `umask`, session and group, gives SIGPIPE and SIGXFSZ their defaults back
  (the runtime ignores the first), and tries `execve` on each candidate.
- An error comes back through a pipe that `exec` closes: its number and which step it was, for CPython's exception
  with CPython's `filename` (the program, or `cwd`).

**Windows.** `CreateProcessW` with the line of `list2cmdline`, the three handles made inheritable for this child alone
(`PROC_THREAD_ATTRIBUTE_HANDLE_LIST`), the environment block, `creationflags` and `startupinfo`. `shell=True` is
`cmd.exe /c` through `ComSpec`, `/bin/sh -c` elsewhere.

Every descriptor that Snakehead opens is closed in a child already, so that a child started by another thread meanwhile
keeps no pipe open. What `print()` has not written yet is not flushed first, as CPython's is not.

## 3. Waiting

A record in C, as a file's, holds the child's number (a handle on Windows) and its status, under a lock: one thread
reaps it, the others find the status. `send_signal()` polls first, under that lock, so that no other process that has
got the number is sent one.

- `wait()` without a timeout is one `waitpid`; with one, `waitpid(WNOHANG)` and sleeps of 0.5 ms doubled up to 50 ms, as
  CPython's. On Windows `WaitForSingleObject` in pieces of 100 ms, so that a Ctrl+C is seen.
- Each is a `Blocked` region (`Semantic.Ffi.waiting`): other threads collect meanwhile.
- `EINTR` comes back to Python code, which runs `check_signals()` and goes on: `KeyboardInterrupt` ends the wait, and
  `run()` and `call()` then give the child a quarter of a second, as CPython's.
- A `Popen` that the program lets go of while its child runs: its finalizer puts the number on a list in C, which the next start
  reaps, where CPython has `_active`. No `ResourceWarning`, as for files.

## 4. communicate()

Reading two pipes and writing a third without a deadlock needs all three at once, and must not make the program one
with threads.

- **POSIX**: `poll()` over what is open, in C, for the time that is left; then one `read` of 32 KiB or one `write` of `PIPE_BUF`
  for each that is ready, in Python code, as CPython's selector loop.
- **Windows**, whose pipes cannot be polled: up to three threads of the system's own in the C unit, which touch C memory
  alone, no object and nothing of the runtime's. The caller waits for them, with the time that is left. After a timeout
  they stay, and a second `communicate()` goes on with what they have, as CPython's threads do.
- After `TimeoutExpired` what was read is kept, and `communicate()` may be called again; `run(timeout=)` kills the child first.
- A `BrokenPipeError` of the input is ignored. Text is decoded once whole, with universal newlines.

`Popen.stdin`, `.stdout` and `.stderr` are the files of `io`, so that they are flushed, closed and shared by threads as
any other.

## 5. What stays out

- `preexec_fn`: Python code between fork and exec, with other threads' locks held. A compile error that names
  `start_new_session=`, `process_group=`, `umask=` and `cwd=`.
- `user=`, `group=`, `extra_groups=`, `pipesize=`: later. `bytes` as arguments, paths or in `env`.
- Builds without files have no `subprocess`; on WebAssembly a start raises CPython's `OSError` (ENOTSUP) there. A
  program under a host starts no child by itself, as it opens no file.

## 6. Steps

1. The hook (section 1), with cases of its own.
2. POSIX: start, wait, `communicate()`, `run()` and what stands on it; `tests/cases/std_subprocess.py`, whose child is the program
   itself where it can be (`sys.argv`), `/bin/sh` for the rest; errors, timeouts and Ctrl+C in `tests/io`.
3. Windows, on CI's machines: quoting (`list2cmdline`'s tests are the same everywhere), handles, `communicate()`.
4. CPython's own `test_subprocess.py`, as far as its helpers go (most of its children are `sys.executable -c`, a CPython), and
   the threads' tests: many children at once from several threads, under ThreadSanitizer.
