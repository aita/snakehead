# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="attr-defined"
# subprocess - Subprocesses with accessible I/O streams (CPython's Lib/subprocess.py, changed)
#
# Copyright (c) 2003-2005 by Peter Astrand <astrand@lysator.liu.se>
#
# Licensed to PSF under a Contributor Agreement.
"""Subprocesses with accessible I/O streams

This module allows you to spawn processes, connect to their
input/output/error pipes, and obtain their return codes.

For a complete description of this module see the Python documentation.

Main API
========
run(...): Runs a command, waits for it to complete, then returns a
          CompletedProcess instance.
Popen(...): A class for flexibly executing a command in a new process

Constants
---------
DEVNULL: Special value that indicates that os.devnull should be used
PIPE:    Special value that indicates a pipe should be created
STDOUT:  Special value that indicates that stderr should go to stdout


Older API
=========
call(...): Runs a command, waits for it to complete, then returns
    the return code.
check_call(...): Same as call() but raises CalledProcessError()
    if return code is not 0
check_output(...): Same as check_call() but returns the contents of
    stdout instead of a return code
getoutput(...): Runs a command in the shell, waits for it to complete,
    then returns the output
getstatusoutput(...): Runs a command in the shell, waits for it to complete,
    then returns a (exitcode, output) tuple

Snakehead: CPython 3.14's, over C functions of its own (snakehead_system; docs/design/subprocess.md). Not
here: preexec_fn=, user=, group=, extra_groups= and bytes as arguments, paths or in env. A Popen that is
let go of while its child runs warns of nothing.
"""
from __future__ import annotations

import io
import os
from collections.abc import Iterable
from time import monotonic as _time
from typing import IO, Any, Final, Literal, TypeAlias, overload

from snakehead_files import EINTR, StrPath, check_signals, encode_path, fspath, os_error, path_error, taken
from snakehead_system import ffi, lib

__all__ = ["Popen", "PIPE", "STDOUT", "call", "check_call", "getstatusoutput",
           "getoutput", "check_output", "run", "CalledProcessError", "DEVNULL",
           "SubprocessError", "TimeoutExpired", "CompletedProcess", "list2cmdline",
           "_snk_new_Popen", "_snk_class_Popen_bytes", "_snk_class_Popen_str", "_snk_on_this_system",
           "_snk_given_bytes", "_snk_given_expired", "_snk_given_failed", "_snk_given_text"]

PIPE: Final = -1
STDOUT: Final = -2
DEVNULL: Final = -3

_File: TypeAlias = int | io.IOBase | None
_Command: TypeAlias = str | list[str]
_Output: TypeAlias = str | bytes | None

# snakehead_system_build.py's
_RUNS: Final = -1000000
_CLOSE: Final = 1
_SIGNALS: Final = 2
_SESSION: Final = 4
_CWD: Final = 8
_ENV: Final = 16


def _snk_on_this_system() -> None:
    """What an import of the module runs (Syntax.Implicit_import.some_systems)."""
    missing = lib.sys_no_children()
    if missing:
        raise ImportError(f"subprocess is not supported on {'Windows' if missing == 1 else 'WebAssembly'} yet")


class SubprocessError(Exception):
    pass


class CalledProcessError(SubprocessError):
    """Raised when run() is called with check=True and the process
    returns a non-zero exit status.

    Attributes:
      cmd, returncode, stdout, stderr, output
    """

    def __init__(self, returncode: int, cmd: _Command, output: _Output = None, stderr: _Output = None) -> None:
        super().__init__(returncode, _argument(cmd))
        self.returncode = returncode
        self.cmd = cmd
        self._given_cmd: Any = _argument(cmd)   # (as dynamic code gave it, a tuple too: its `cmd`, and what the text shows)
        self._shown = _shown(cmd)
        self.output = output
        self.stderr = stderr

    def __str__(self) -> str:
        if self.returncode < 0:
            name = taken(lib.sys_signal_name(-self.returncode)).decode()
            if name:
                return f"Command '{self._shown}' died with <Signals.{name}: {-self.returncode}>."
            return f"Command '{self._shown}' died with unknown signal {-self.returncode}."
        return f"Command '{self._shown}' returned non-zero exit status {self.returncode}."

    @property
    def stdout(self) -> _Output:
        """Alias for output attribute, to match stderr"""
        return self.output


def _float(seconds: int | float) -> float:
    return seconds if isinstance(seconds, float) else float(seconds)


class TimeoutExpired(SubprocessError):
    """This exception is raised when the timeout expires while waiting for a
    child process.

    Attributes:
        cmd, output, stdout, stderr, timeout
    """

    def __init__(self, cmd: _Command, timeout: int | float, output: _Output = None, stderr: _Output = None) -> None:
        super().__init__(_argument(cmd), timeout)
        self.cmd = cmd
        self._given_cmd: Any = _argument(cmd)
        self._shown = _shown(cmd)
        self.timeout = _float(timeout)
        self._given_timeout: int | float = timeout   # (as it was given: what the text shows, and `timeout` for dynamic code)
        self.output = output
        self.stderr = stderr

    def __str__(self) -> str:
        return f"Command '{self._shown}' timed out after {self._given_timeout} seconds"

    @property
    def stdout(self) -> _Output:
        return self.output


def _argument(cmd: _Command) -> Any:
    """The command as an exception's args hold it."""
    if isinstance(cmd, str):
        return cmd
    words: list[Any] = [word for word in cmd]
    return words


def _shown(cmd: _Command) -> str:
    return cmd if isinstance(cmd, str) else str(cmd)


class CompletedProcess[T]:
    """A process that has finished running.

    This is returned by run().

    Attributes:
      args: The list or str args passed to run().
      returncode: The exit code of the process, negative for signals.
      stdout: The standard output (None if not captured).
      stderr: The standard error (None if not captured).

    Snakehead: reading a stdout or stderr that was not captured is a TypeError, as typed code cannot
    be given None there.
    """

    def __init__(self, args: _Command, returncode: int, stdout: T | None = None, stderr: T | None = None) -> None:
        self.args = args
        self.returncode = returncode
        self._stdout = stdout
        self._stderr = stderr
        # the two for CalledProcessError, which run() gives
        self._output: _Output = None
        self._errors: _Output = None

    @property
    def stdout(self) -> T:
        out = self._stdout
        if out is None:
            raise TypeError("CompletedProcess.stdout is None: it was not captured (stdout=PIPE or capture_output=True)")
        return out

    @property
    def stderr(self) -> T:
        err = self._stderr
        if err is None:
            raise TypeError("CompletedProcess.stderr is None: it was not captured (stderr=PIPE or capture_output=True)")
        return err

    def __repr__(self) -> str:
        shown = f"CompletedProcess(args={self.args!r}, returncode={self.returncode}"
        if self._stdout is not None:
            shown += f", stdout={self._stdout!r}"
        if self._stderr is not None:
            shown += f", stderr={self._stderr!r}"
        return shown + ")"

    def check_returncode(self) -> None:
        """Raise CalledProcessError if the exit code is non-zero."""
        if self.returncode:
            raise CalledProcessError(self.returncode, self.args, self._output, self._errors)


def list2cmdline(seq: Iterable[str]) -> str:
    """
    Translate a sequence of arguments into a command line
    string, using the same rules as the MS C runtime:

    1) Arguments are delimited by white space, which is either a
       space or a tab.

    2) A string surrounded by double quotation marks is
       interpreted as a single argument, regardless of white space
       contained within.  A quoted string can be embedded in an
       argument.

    3) A double quotation mark preceded by a backslash is
       interpreted as a literal double quotation mark.

    4) Backslashes are interpreted literally, unless they
       immediately precede a double quotation mark.

    5) If backslashes immediately precede a double quotation mark,
       every pair of backslashes is interpreted as a literal
       backslash.  If the number of backslashes is odd, the last
       backslash escapes the next double quotation mark as
       described in rule 3.
    """

    # See
    # http://msdn.microsoft.com/en-us/library/17w5ykft.aspx
    # or search http://msdn.microsoft.com for
    # "Parsing C++ Command-Line Arguments"
    result: list[str] = []
    needquote = False
    for arg in seq:
        bs_buf: list[str] = []

        # Add a space to separate this argument from the others
        if result:
            result.append(' ')

        needquote = (" " in arg) or ("\t" in arg) or not arg
        if needquote:
            result.append('"')

        for c in arg:
            if c == '\\':
                # Don't know if we need to double yet.
                bs_buf.append(c)
            elif c == '"':
                # Double backslashes.
                result.append('\\' * len(bs_buf)*2)
                bs_buf = []
                result.append('\\"')
            else:
                # Normal char
                if bs_buf:
                    result.extend(bs_buf)
                    bs_buf = []
                result.append(c)

        # Add remaining backslashes, if any.
        if bs_buf:
            result.extend(bs_buf)

        if needquote:
            result.extend(bs_buf)
            result.append('"')

    return ''.join(result)


# -- starting a child -------------------------------------------------------------------------


class _Pipes:
    """The descriptors of a child's three files: the child's ends, and the parent's, which are -1 without
    a pipe, as the child's are where it has the parent's own file."""

    def __init__(self) -> None:
        self.p2cread = -1
        self.p2cwrite = -1
        self.c2pread = -1
        self.c2pwrite = -1
        self.errread = -1
        self.errwrite = -1
        self.devnull = -1
        self.pipes: list[int] = []   # the child's ends, which the parent closes

    def take_input(self) -> io.FileIO:
        """The parent's end of the child's input as a file, which closes it from here on."""
        raw = io.FileIO(self.p2cwrite, "wb")
        self.p2cwrite = -1
        return raw

    def take_output(self) -> io.FileIO:
        raw = io.FileIO(self.c2pread, "rb")
        self.c2pread = -1
        return raw

    def take_errors(self) -> io.FileIO:
        raw = io.FileIO(self.errread, "rb")
        self.errread = -1
        return raw

    def null(self) -> int:
        if self.devnull == -1:
            self.devnull = os.open(os.devnull, os.O_RDWR)
        return self.devnull

    def open(self, stdin: _File, stdout: _File, stderr: _File) -> None:
        if stdin is None:
            pass
        elif isinstance(stdin, int):
            if stdin == PIPE:
                self.p2cread, self.p2cwrite = os.pipe()
                self.pipes.append(self.p2cread)
            elif stdin == DEVNULL:
                self.p2cread = self.null()
            else:
                self.p2cread = stdin
        else:
            self.p2cread = stdin.fileno()
        if stdout is None:
            pass
        elif isinstance(stdout, int):
            if stdout == PIPE:
                self.c2pread, self.c2pwrite = os.pipe()
                self.pipes.append(self.c2pwrite)
            elif stdout == DEVNULL:
                self.c2pwrite = self.null()
            else:
                self.c2pwrite = stdout
        else:
            self.c2pwrite = stdout.fileno()
        if stderr is None:
            pass
        elif isinstance(stderr, int):
            if stderr == PIPE:
                self.errread, self.errwrite = os.pipe()
                self.pipes.append(self.errwrite)
            elif stderr == STDOUT:
                self.errwrite = self.c2pwrite if self.c2pwrite != -1 else 1
            elif stderr == DEVNULL:
                self.errwrite = self.null()
            else:
                self.errwrite = stderr
        else:
            self.errwrite = stderr.fileno()

    def close_childs(self) -> None:
        """The child has its ends: the parent's copies of them."""
        ends = self.pipes
        self.pipes = []
        if self.devnull != -1:
            ends.append(self.devnull)
            self.devnull = -1
        for fd in ends:
            _close(fd)

    def close(self) -> None:
        """There is no child: every end that no file has."""
        self.close_childs()
        for fd in [self.p2cwrite, self.c2pread, self.errread]:
            if fd != -1:
                _close(fd)


def _close(fd: int) -> None:
    lib.sys_close(fd)   # (an error of it tells nothing here)


def _part(fd: int) -> bytes:
    """What a pipe has now, once it is known to have something, or its end."""
    r = lib.sys_read(fd, 65536, 0)
    if r < 0:
        raise os_error(r)
    return taken(r)


def _joined(texts: list[bytes]) -> bytes:
    """The texts one after another with a NUL after each, as C reads them."""
    for t in texts:
        if b"\0" in t:
            raise ValueError("embedded null byte")
    return b"\0".join(texts) + b"\0"


def _exec_path(env: dict[str, str] | None) -> list[str]:
    path = os.environ.get("PATH") if env is None else env.get("PATH")
    return (os.defpath if path is None else path).split(os.pathsep)


class Popen[T]:
    """ Execute a child program in a new process.

    For a complete description of the arguments see the Python documentation.

    Arguments:
      args: A string, or a sequence of program arguments.

      bufsize: supplied as the buffering argument to the open() function when
          creating the stdin/stdout/stderr pipe file objects

      executable: A replacement program to execute.

      stdin, stdout and stderr: These specify the executed programs' standard
          input, standard output and standard error file handles, respectively.

      close_fds: Controls closing or inheriting of file descriptors.

      shell: If true, the command will be executed through the shell.

      cwd: Sets the current directory before the child is executed.

      env: Defines the environment variables for the new process.

      text: If true, decode stdin, stdout and stderr using the given encoding
          (if set) or the system default otherwise.

      universal_newlines: Alias of text, provided for backwards compatibility.

      startupinfo and creationflags (Windows only)

      restore_signals (POSIX only)

      start_new_session (POSIX only)

      process_group (POSIX only)

      pass_fds (POSIX only)

      umask (POSIX only)

      encoding and errors: Text mode encoding and error handling to use for
          file objects stdin, stdout and stderr.

    Attributes:
        stdin, stdout, stderr, pid, returncode

    Snakehead: Popen[str] and Popen[bytes] are the two classes below, which have the files.
    """

    def __init__(self, args: _Command, encoding: str, errors: str) -> None:
        self.args = args
        self.pid = 0
        self.returncode: int | None = None
        self.encoding = encoding
        self.errors = errors
        # How long to resume waiting on a child after the first ^C.
        self._sigint_wait_secs = 0.25
        self._record = ffi.gc(lib.file_new(-1, 0, 0), lib.file_free)
        # the parent's ends of the pipes, whatever they are of
        self._in: io.IOBase | None = None
        self._out: io.IOBase | None = None
        self._err: io.IOBase | None = None
        self._communication_started = False
        self._input = b""
        self._input_offset = 0
        self._outs: list[bytes] = []
        self._errs: list[bytes] = []

    def _execute(self, args: _Command, executable: StrPath | None, close_fds: bool, shell: bool, cwd: StrPath | None,
                 env: dict[str, str] | None, restore_signals: bool, start_new_session: bool, pass_fds: list[int], umask: int,
                 process_group: int, pipes: _Pipes) -> None:
        argv = [args] if isinstance(args, str) else list(args)
        program = None if executable is None else fspath(executable)
        if shell:
            argv = ["/bin/sh", "-c"] + argv
            if program is not None:
                argv[0] = program
        name = argv[0] if program is None else program
        how = 0
        given: list[bytes] = []
        if env is not None:
            how |= _ENV
            for k, v in env.items():
                if "=" in k:
                    raise ValueError("illegal environment variable name")
                given.append(encode_path(k) + b"=" + encode_path(v))
        if os.path.dirname(name):
            programs = [encode_path(name)]
        else:
            programs = [encode_path(os.path.join(d, name)) for d in _exec_path(env)]
        directory = b""
        where = ""
        if cwd is not None:
            how |= _CWD
            where = fspath(cwd)
            directory = encode_path(where)
        if close_fds or pass_fds:
            how |= _CLOSE
        if restore_signals:
            how |= _SIGNALS
        if start_new_session:
            how |= _SESSION
        kept = " ".join(str(fd) for fd in sorted(set(pass_fds))).encode()
        r = lib.child_start(self._record, _joined([encode_path(a) for a in argv]), len(argv), _joined(programs), len(programs),
                            _joined(given), len(given), directory, pipes.p2cread, pipes.c2pwrite, pipes.errwrite, kept, len(set(pass_fds)),
                            how, umask, process_group)
        if r < 0:
            step = lib.child_step()
            if step == 0:
                raise os_error(r)
            raise path_error(r, where if step == 1 else name)
        self.pid = r

    def _failed(self, pipes: _Pipes) -> None:
        """No child: what was opened for it closed."""
        for f in [self._in, self._out, self._err]:
            if f is not None:
                try:
                    f.close()
                except OSError:
                    pass
        pipes.close()

    def __repr__(self) -> str:
        shown = f"<Popen: returncode: {self.returncode} args: {self.args!r}>"
        if len(shown) > 80:
            shown = shown[:76] + "...>"
        return shown

    # -- its end

    def poll(self) -> int | None:
        """Check if child process has terminated. Set and return returncode
        attribute."""
        if self.returncode is None:
            code = lib.child_poll(self._record)
            if code != _RUNS:
                self.returncode = code
        return self.returncode

    def _wait(self, timeout: int | float | None) -> int:
        endtime = 0.0 if timeout is None else _time() + _float(timeout)
        while True:
            code = self.poll()
            if code is not None:
                return code
            ms = -1
            if timeout is not None:
                left = endtime - _time()
                if left <= 0:
                    raise TimeoutExpired(self.args, timeout)
                ms = int(left * 1000) + 1
            if lib.child_sleep(self._record, ms) == EINTR:
                check_signals()

    def _wait_politely(self, timeout: int | float | None) -> None:
        """After a first ^C: the child, which most likely got it as well, has a moment to end."""
        moment = self._sigint_wait_secs if timeout is None else min(self._sigint_wait_secs, _float(timeout))
        self._sigint_wait_secs = 0.0   # nothing else should wait
        try:
            self._wait(moment)
        except TimeoutExpired:
            pass

    def wait(self, timeout: int | float | None = None) -> int:
        """Wait for child process to terminate; returns self.returncode."""
        endtime = 0.0 if timeout is None else _time() + _float(timeout)
        try:
            return self._wait(timeout)
        except KeyboardInterrupt:
            self._wait_politely(None if timeout is None else endtime - _time())
            raise

    def send_signal(self, sig: int) -> None:
        """Send a signal to the process."""
        if self.poll() is None:
            r = lib.child_signal(self._record, sig)
            if r < 0:
                raise os_error(r)

    def terminate(self) -> None:
        """Terminate the process with SIGTERM
        """
        self.send_signal(15)

    def kill(self) -> None:
        """Kill the process with SIGKILL
        """
        self.send_signal(9)

    def _leave(self, interrupted: bool) -> None:
        """__exit__()'s: the files closed, the child waited for."""
        if self._out is not None:
            self._out.close()
        if self._err is not None:
            self._err.close()
        try:   # Flushing a BufferedWriter may raise an error
            if self._in is not None:
                self._in.close()
        finally:
            if interrupted:
                # the child has most likely got the ^C as well: no wait without an end
                if self._sigint_wait_secs > 0:
                    self._wait_politely(None)
            else:
                # Wait for the process to terminate, to avoid zombies.
                self.wait()

    # -- communicate()

    def _simple(self, input_given: bool, timeout: int | float | None) -> bool:
        """Whether one file at most is a pipe, and nothing else has to be watched."""
        if self._communication_started and input_given:
            raise ValueError("Cannot send input after starting communication")
        pipes = (self._in is not None) + (self._out is not None) + (self._err is not None)
        return timeout is None and not self._communication_started and pipes <= 1

    def _close_in(self) -> None:
        try:
            if self._in is not None:
                self._in.close()
        except BrokenPipeError:
            pass   # communicate() must ignore broken pipe errors.

    def _exchange(self, data: bytes, timeout: int | float | None) -> None:
        """data to the child's input, its output and errors to _outs and _errs, all at once, and its end."""
        endtime = 0.0 if timeout is None else _time() + _float(timeout)
        try:
            self._all_at_once(data, timeout, endtime)
        except KeyboardInterrupt:
            self._wait_politely(None if timeout is None else endtime - _time())
            raise
        finally:
            self._communication_started = True
        try:
            self.wait(None if timeout is None else endtime - _time())
        except TimeoutExpired:
            raise TimeoutExpired(self.args, 0.0 if timeout is None else timeout) from None

    def _all_at_once(self, data: bytes, timeout: int | float | None, endtime: float) -> None:
        if not self._communication_started:
            if self._in is not None and not self._in.closed:
                try:
                    self._in.flush()
                except BrokenPipeError:
                    pass   # communicate() must ignore BrokenPipeError.
                if not data:
                    self._close_in()
            self._input = data
        while True:
            into = -1
            out = -1
            err = -1
            if self._in is not None and not self._in.closed and self._input:
                into = self._in.fileno()
            if self._out is not None and not self._out.closed:
                out = self._out.fileno()
            if self._err is not None and not self._err.closed:
                err = self._err.fileno()
            if into == -1 and out == -1 and err == -1:
                return
            ms = -1
            if timeout is not None:
                left = endtime - _time()
                if left <= 0:
                    raise self._expired(timeout)
                ms = int(left * 1000) + 1
            ready = lib.child_ready(into, out, err, ms)
            if ready == EINTR:
                check_signals()
                continue
            if ready < 0:
                raise os_error(ready)
            if timeout is not None and _time() > endtime:
                raise self._expired(timeout)
            if ready & 1:
                try:
                    self._input_offset += os.write(into, self._input[self._input_offset : self._input_offset + 4096])
                    if self._input_offset >= len(self._input):
                        self._close_in()
                except BrokenPipeError:
                    self._close_in()
            if ready & 2:
                part = _part(out)
                if part:
                    self._outs.append(part)
                elif self._out is not None:
                    self._out.close()
            if ready & 4:
                part = _part(err)
                if part:
                    self._errs.append(part)
                elif self._err is not None:
                    self._err.close()

    def _expired(self, timeout: int | float) -> TimeoutExpired:
        return TimeoutExpired(self.args, timeout, b"".join(self._outs) if self._outs else None, b"".join(self._errs) if self._errs else None)


def _checked(stdout: _File, startupinfo: int | None, creationflags: int) -> None:
    if isinstance(stdout, int) and stdout == STDOUT:
        raise ValueError("STDOUT can only be used for stderr")
    if creationflags != 0 and os.name != "nt":
        raise ValueError("creationflags is only supported on Windows platforms")


def _text_mode(encoding: str | None, errors: str | None, text: bool | None, universal_newlines: bool | None) -> bool:
    if text is not None and universal_newlines is not None and universal_newlines != text:
        raise SubprocessError("Cannot disambiguate when both text and universal_newlines are supplied but different. Pass one or the other.")
    if (encoding is not None and encoding != "") or (errors is not None and errors != ""):
        return True
    return (text is not None and text) or (universal_newlines is not None and universal_newlines)


class _snk_class_Popen_bytes(Popen[bytes]):
    def __init__(self, args: _Command | os.PathLike[str], bufsize: int, executable: StrPath | None, stdin: _File,
                 stdout: _File, stderr: _File, close_fds: bool, shell: bool, cwd: StrPath | None, env: dict[str,
                 str] | None, restore_signals: bool, start_new_session: bool, pass_fds: list[int], umask: int,
                 process_group: int | None) -> None:
        super().__init__(_command(args, shell), "", "")
        self.stdin: IO[bytes] | None = None
        self.stdout: IO[bytes] | None = None
        self.stderr: IO[bytes] | None = None
        pipes = _Pipes()
        try:
            pipes.open(stdin, stdout, stderr)
            if pipes.p2cwrite != -1:
                raw = pipes.take_input()
                if bufsize == 0:
                    self.stdin = raw
                    self._in = raw
                else:
                    into = io.BufferedWriter(raw, bufsize if bufsize > 1 else 131072)
                    self.stdin = into
                    self._in = into
            if pipes.c2pread != -1:
                raw = pipes.take_output()
                if bufsize == 0:
                    self.stdout = raw
                    self._out = raw
                else:
                    outof = io.BufferedReader(raw, bufsize if bufsize > 1 else 131072)
                    self.stdout = outof
                    self._out = outof
            if pipes.errread != -1:
                raw = pipes.take_errors()
                if bufsize == 0:
                    self.stderr = raw
                    self._err = raw
                else:
                    outof = io.BufferedReader(raw, bufsize if bufsize > 1 else 131072)
                    self.stderr = outof
                    self._err = outof
            self._execute(self.args, executable, close_fds, shell, cwd, env, restore_signals, start_new_session, pass_fds, umask,
                          -1 if process_group is None else process_group, pipes)
        except BaseException:
            self._failed(pipes)
            raise
        pipes.close_childs()

    @property
    def text_mode(self) -> bool:
        return False

    @property
    def universal_newlines(self) -> bool:
        return False

    def __enter__(self) -> "Popen[bytes]":
        return self

    def __exit__(self, exc_type: type[BaseException] | None, value: BaseException | None, traceback: object) -> None:
        self._leave(isinstance(value, KeyboardInterrupt))

    def communicate(self, input: bytes | None = None, timeout: int | float | None = None) -> tuple[bytes, bytes]:
        """Interact with process: Send data to stdin and close it.
        Read data from stdout and stderr, until end-of-file is
        reached.  Wait for process to terminate.

        The optional "input" argument should be data to be sent to the
        child process, or None, if no data should be sent to the child.
        communicate() returns a tuple (stdout, stderr).

        By default, all communication is in bytes, and therefore any
        "input" should be bytes, and the (stdout, stderr) will be bytes.
        If in text mode (indicated by self.text_mode), any "input" should
        be a string, and (stdout, stderr) will be strings decoded
        according to locale encoding, or by "encoding" if set. Text mode
        is triggered by setting any of text, encoding, errors or
        universal_newlines.

        Snakehead: of a file that is no pipe, an empty text or bytes, where CPython gives None.
        """
        out: bytes | None = None
        err: bytes | None = None
        if self._simple(input is not None and len(input) > 0, timeout):
            if self.stdin is not None:
                if input is not None and len(input) > 0:
                    try:
                        self.stdin.write(input)
                    except BrokenPipeError:
                        pass   # communicate() must ignore broken pipe errors.
                self._close_in()
            if self.stdout is not None:
                out = self.stdout.read()
                self.stdout.close()
            if self.stderr is not None:
                err = self.stderr.read()
                self.stderr.close()
            self.wait()
        else:
            self._exchange(b"" if input is None else input, timeout)
            out = b"".join(self._outs)
            err = b"".join(self._errs)
        return b"" if out is None else out, b"" if err is None else err


class _snk_class_Popen_str(Popen[str]):
    def __init__(self, args: _Command | os.PathLike[str], bufsize: int, executable: StrPath | None, stdin: _File,
                 stdout: _File, stderr: _File, close_fds: bool, shell: bool, cwd: StrPath | None, env: dict[str,
                 str] | None, restore_signals: bool, start_new_session: bool, pass_fds: list[int], umask: int,
                 process_group: int | None, encoding: str | None = None, errors: str | None = None) -> None:
        super().__init__(_command(args, shell), encoding or "utf-8", errors or "strict")
        self.stdin: IO[str] | None = None
        self.stdout: IO[str] | None = None
        self.stderr: IO[str] | None = None
        pipes = _Pipes()
        try:
            pipes.open(stdin, stdout, stderr)
            if pipes.p2cwrite != -1:
                raw = io.BufferedWriter(pipes.take_input(), bufsize if bufsize > 1 else 131072)
                into = io.TextIOWrapper(raw, self.encoding, self.errors, None, bufsize == 1, bufsize == 0)
                self.stdin = into
                self._in = into
            if pipes.c2pread != -1:
                outof = self._reader(pipes.take_output(), bufsize)
                self.stdout = outof
                self._out = outof
            if pipes.errread != -1:
                outof = self._reader(pipes.take_errors(), bufsize)
                self.stderr = outof
                self._err = outof
            self._execute(self.args, executable, close_fds, shell, cwd, env, restore_signals, start_new_session, pass_fds, umask,
                          -1 if process_group is None else process_group, pipes)
        except BaseException:
            self._failed(pipes)
            raise
        pipes.close_childs()

    def _reader(self, raw: io.FileIO, bufsize: int) -> io.TextIOWrapper:
        # (without a buffer: one of 1 byte, past which every piece goes)
        size = 1 if bufsize == 0 else bufsize if bufsize > 1 else 131072
        return io.TextIOWrapper(io.BufferedReader(raw, size), self.encoding, self.errors)

    @property
    def text_mode(self) -> bool:
        return True

    @property
    def universal_newlines(self) -> bool:
        return True

    def __enter__(self) -> "Popen[str]":
        return self

    def __exit__(self, exc_type: type[BaseException] | None, value: BaseException | None, traceback: object) -> None:
        self._leave(isinstance(value, KeyboardInterrupt))

    def _text(self, parts: list[bytes]) -> str:
        """The parts decoded, with universal newlines."""
        with io.TextIOWrapper(io.BytesIO(b"".join(parts)), self.encoding, self.errors) as f:
            return f.read()

    def communicate(self, input: str | None = None, timeout: int | float | None = None) -> tuple[str, str]:
        """Interact with process: Send data to stdin and close it.
        Read data from stdout and stderr, until end-of-file is
        reached.  Wait for process to terminate.

        The optional "input" argument should be data to be sent to the
        child process, or None, if no data should be sent to the child.
        communicate() returns a tuple (stdout, stderr).

        By default, all communication is in bytes, and therefore any
        "input" should be bytes, and the (stdout, stderr) will be bytes.
        If in text mode (indicated by self.text_mode), any "input" should
        be a string, and (stdout, stderr) will be strings decoded
        according to locale encoding, or by "encoding" if set. Text mode
        is triggered by setting any of text, encoding, errors or
        universal_newlines.

        Snakehead: of a file that is no pipe, an empty text or bytes, where CPython gives None.
        """
        out: str | None = None
        err: str | None = None
        if self._simple(input is not None and len(input) > 0, timeout):
            if self.stdin is not None:
                if input is not None and len(input) > 0:
                    try:
                        self.stdin.write(input)
                    except BrokenPipeError:
                        pass   # communicate() must ignore broken pipe errors.
                self._close_in()
            if self.stdout is not None:
                out = self.stdout.read()
                self.stdout.close()
            if self.stderr is not None:
                err = self.stderr.read()
                self.stderr.close()
            self.wait()
        else:
            data = b"" if input is None else input.encode(self.encoding, self.errors)  # snakehead: ignore[cpython-may-diff]
            self._exchange(data, timeout)
            out = self._text(self._outs)
            err = self._text(self._errs)
        return "" if out is None else out, "" if err is None else err


def _command(args: _Command | os.PathLike[str], shell: bool) -> _Command:
    """args, a path as its text."""
    if isinstance(args, str):
        return args
    if isinstance(args, list):
        return args
    if shell:
        raise TypeError("path-like args is not allowed when shell is true")
    return fspath(args)


@overload
def _snk_new_Popen(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
                   stdin: _File = None, stdout: _File = None, stderr: _File = None, preexec_fn: None = None,
                   close_fds: bool = True, shell: bool = False, cwd: StrPath | None = None, env: dict[str,
                   str] | None = None, universal_newlines: bool | None = None, startupinfo: None = None,
                   creationflags: int = 0, restore_signals: bool = True, start_new_session: bool = False,
                   pass_fds: list[int] | None = None, *, text: Literal[True], encoding: str | None = None,
                   errors: str | None = None, user: None = None, group: None = None, extra_groups: None = None,
                   umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> Popen[str]: ...
@overload
def _snk_new_Popen(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
                   stdin: _File = None, stdout: _File = None, stderr: _File = None, preexec_fn: None = None,
                   close_fds: bool = True, shell: bool = False, cwd: StrPath | None = None, env: dict[str,
                   str] | None = None, universal_newlines: bool | None = None, startupinfo: None = None,
                   creationflags: int = 0, restore_signals: bool = True, start_new_session: bool = False,
                   pass_fds: list[int] | None = None, *, text: bool | None = None, encoding: str,
                   errors: str | None = None, user: None = None, group: None = None, extra_groups: None = None,
                   umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> Popen[str]: ...
@overload
def _snk_new_Popen(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
                   stdin: _File = None, stdout: _File = None, stderr: _File = None, preexec_fn: None = None,
                   close_fds: bool = True, shell: bool = False, cwd: StrPath | None = None, env: dict[str,
                   str] | None = None, universal_newlines: bool | None = None, startupinfo: None = None,
                   creationflags: int = 0, restore_signals: bool = True, start_new_session: bool = False,
                   pass_fds: list[int] | None = None, *, text: bool | None = None, encoding: str | None = None,
                   errors: str, user: None = None, group: None = None, extra_groups: None = None, umask: int = -1,
                   pipesize: int = -1, process_group: int | None = None) -> Popen[str]: ...
@overload
def _snk_new_Popen(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
                   stdin: _File = None, stdout: _File = None, stderr: _File = None, preexec_fn: None = None,
                   close_fds: bool = True, shell: bool = False, cwd: StrPath | None = None, env: dict[str,
                   str] | None = None, *, universal_newlines: Literal[True], startupinfo: None = None,
                   creationflags: int = 0, restore_signals: bool = True, start_new_session: bool = False,
                   pass_fds: list[int] | None = None, text: bool | None = None, encoding: str | None = None,
                   errors: str | None = None, user: None = None, group: None = None, extra_groups: None = None,
                   umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> Popen[str]: ...
@overload
def _snk_new_Popen(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
                   stdin: _File = None, stdout: _File = None, stderr: _File = None, preexec_fn: None = None,
                   close_fds: bool = True, shell: bool = False, cwd: StrPath | None = None, env: dict[str,
                   str] | None = None, universal_newlines: None = None, startupinfo: None = None,
                   creationflags: int = 0, restore_signals: bool = True, start_new_session: bool = False,
                   pass_fds: list[int] | None = None, *, text: None = None, encoding: None = None,
                   errors: None = None, user: None = None, group: None = None, extra_groups: None = None,
                   umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> Popen[bytes]: ...
@overload
def _snk_new_Popen(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
                   stdin: _File = None, stdout: _File = None, stderr: _File = None, preexec_fn: None = None,
                   close_fds: bool = True, shell: bool = False, cwd: StrPath | None = None, env: dict[str,
                   str] | None = None, universal_newlines: None = None, startupinfo: None = None,
                   creationflags: int = 0, restore_signals: bool = True, start_new_session: bool = False,
                   pass_fds: list[int] | None = None, *, text: Literal[False], encoding: None = None,
                   errors: None = None, user: None = None, group: None = None, extra_groups: None = None,
                   umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> Popen[bytes]: ...
def _snk_new_Popen(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
                   stdin: _File = None, stdout: _File = None, stderr: _File = None, preexec_fn: int | None = None,
                   close_fds: bool = True, shell: bool = False, cwd: StrPath | None = None, env: dict[str,
                   str] | None = None, universal_newlines: bool | None = None, startupinfo: int | None = None,
                   creationflags: int = 0, restore_signals: bool = True, start_new_session: bool = False,
                   pass_fds: list[int] | None = None, *, text: bool | None = None, encoding: str | None = None,
                   errors: str | None = None, user: int | None = None, group: int | None = None, extra_groups: int | None = None,
                   umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> Popen[str] | Popen[bytes]:
    """What a call of Popen(...) is: its arguments choose the class, as typeshed's overloads do."""
    _checked(stdout, startupinfo, creationflags)
    if _text_mode(encoding, errors, text, universal_newlines):
        return _snk_class_Popen_str(args, bufsize, executable, stdin, stdout, stderr, close_fds, shell, cwd, env, restore_signals,
                                    start_new_session, pass_fds or [], umask, process_group, encoding, errors)
    return _snk_class_Popen_bytes(args, bufsize, executable, stdin, stdout, stderr, close_fds, shell, cwd, env, restore_signals,
                                  start_new_session, pass_fds or [], umask, process_group)


def _finished(check: bool, returncode: int, args: _Command, out: _Output, err: _Output) -> None:
    if check and returncode:
        raise CalledProcessError(returncode, args, out, err)


@overload
def run(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None, stdin: _File = None,
        stdout: _File = None, stderr: _File = None, preexec_fn: None = None, close_fds: bool = True,
        shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None,
        universal_newlines: bool | None = None, startupinfo: None = None, creationflags: int = 0,
        restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None, *,
        input: str | None = None, capture_output: bool = False, timeout: int | float | None = None, check: bool = False,
        text: Literal[True], encoding: str | None = None, errors: str | None = None, user: None = None,
        group: None = None, extra_groups: None = None, umask: int = -1, pipesize: int = -1,
        process_group: int | None = None) -> CompletedProcess[str]: ...
@overload
def run(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None, stdin: _File = None,
        stdout: _File = None, stderr: _File = None, preexec_fn: None = None, close_fds: bool = True,
        shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None,
        universal_newlines: bool | None = None, startupinfo: None = None, creationflags: int = 0,
        restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None, *,
        input: str | None = None, capture_output: bool = False, timeout: int | float | None = None, check: bool = False,
        text: bool | None = None, encoding: str, errors: str | None = None, user: None = None, group: None = None,
        extra_groups: None = None, umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> CompletedProcess[str]: ...
@overload
def run(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None, stdin: _File = None,
        stdout: _File = None, stderr: _File = None, preexec_fn: None = None, close_fds: bool = True,
        shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None,
        universal_newlines: bool | None = None, startupinfo: None = None, creationflags: int = 0,
        restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None, *,
        input: str | None = None, capture_output: bool = False, timeout: int | float | None = None, check: bool = False,
        text: bool | None = None, encoding: str | None = None, errors: str, user: None = None, group: None = None,
        extra_groups: None = None, umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> CompletedProcess[str]: ...
@overload
def run(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None, stdin: _File = None,
        stdout: _File = None, stderr: _File = None, preexec_fn: None = None, close_fds: bool = True,
        shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None, *,
        universal_newlines: Literal[True], startupinfo: None = None, creationflags: int = 0,
        restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None,
        input: str | None = None, capture_output: bool = False, timeout: int | float | None = None, check: bool = False,
        text: bool | None = None, encoding: str | None = None, errors: str | None = None, user: None = None,
        group: None = None, extra_groups: None = None, umask: int = -1, pipesize: int = -1,
        process_group: int | None = None) -> CompletedProcess[str]: ...
@overload
def run(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None, stdin: _File = None,
        stdout: _File = None, stderr: _File = None, preexec_fn: None = None, close_fds: bool = True,
        shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None,
        universal_newlines: None = None, startupinfo: None = None, creationflags: int = 0,
        restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None, *,
        input: bytes | None = None, capture_output: bool = False, timeout: int | float | None = None, check: bool = False,
        text: None = None, encoding: None = None, errors: None = None, user: None = None, group: None = None,
        extra_groups: None = None, umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> CompletedProcess[bytes]: ...
@overload
def run(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None, stdin: _File = None,
        stdout: _File = None, stderr: _File = None, preexec_fn: None = None, close_fds: bool = True,
        shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None,
        universal_newlines: None = None, startupinfo: None = None, creationflags: int = 0,
        restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None, *,
        input: bytes | None = None, capture_output: bool = False, timeout: int | float | None = None, check: bool = False,
        text: Literal[False], encoding: None = None, errors: None = None, user: None = None, group: None = None,
        extra_groups: None = None, umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> CompletedProcess[bytes]: ...
def run(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None, stdin: _File = None,
        stdout: _File = None, stderr: _File = None, preexec_fn: int | None = None, close_fds: bool = True,
        shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None,
        universal_newlines: bool | None = None, startupinfo: int | None = None, creationflags: int = 0,
        restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None, *,
        input: str | bytes | None = None, capture_output: bool = False, timeout: int | float | None = None,
        check: bool = False, text: bool | None = None, encoding: str | None = None, errors: str | None = None,
        user: int | None = None, group: int | None = None, extra_groups: int | None = None, umask: int = -1, pipesize: int = -1,
        process_group: int | None = None) -> CompletedProcess[str] | CompletedProcess[bytes]:
    """Run command with arguments and return a CompletedProcess instance.

    The returned instance will have attributes args, returncode, stdout and
    stderr. By default, stdout and stderr are not captured, and those attributes
    will be None. Pass stdout=PIPE and/or stderr=PIPE in order to capture them,
    or pass capture_output=True to capture both.

    If check is True and the exit code was non-zero, it raises a
    CalledProcessError. The CalledProcessError object will have the return code
    in the returncode attribute, and output & stderr attributes if those streams
    were captured.

    If timeout (seconds) is given and the process takes too long,
     a TimeoutExpired exception will be raised.

    There is an optional argument "input", allowing you to
    pass bytes or a string to the subprocess's stdin.  If you use this argument
    you may not also use the Popen constructor's "stdin" argument, as
    it will be used internally.

    By default, all communication is in bytes, and therefore any "input" should
    be bytes, and the stdout and stderr will be bytes. If in text mode, any
    "input" should be a string, and stdout and stderr will be strings decoded
    according to locale encoding, or by "encoding" if set. Text mode is
    triggered by setting any of text, encoding, errors or universal_newlines.

    The other arguments are the same as for the Popen constructor.
    """
    if input is not None:
        if stdin is not None:
            raise ValueError("stdin and input arguments may not both be used.")
        stdin = PIPE
    if capture_output:
        if stdout is not None or stderr is not None:
            raise ValueError("stdout and stderr arguments may not be used with capture_output.")
        stdout = PIPE
        stderr = PIPE
    _checked(stdout, startupinfo, creationflags)
    if _text_mode(encoding, errors, text, universal_newlines):
        if isinstance(input, bytes):
            raise TypeError("input is bytes, and the files are of text")
        return _run_str(_snk_class_Popen_str(args, bufsize, executable, stdin, stdout, stderr, close_fds, shell, cwd, env, restore_signals,
                                             start_new_session, pass_fds or [], umask, process_group, encoding, errors),
                        input, timeout, check)
    if isinstance(input, str):
        raise TypeError("a bytes-like object is required, not 'str'")
    return _run_bytes(_snk_class_Popen_bytes(args, bufsize, executable, stdin, stdout, stderr, close_fds, shell, cwd, env, restore_signals,
                                             start_new_session, pass_fds or [], umask, process_group),
                      input, timeout, check)


def _run_str(process: Popen[str], input: str | None, timeout: int | float | None, check: bool) -> CompletedProcess[str]:
    with process:
        try:
            out, err = process.communicate(input, timeout)
        except TimeoutExpired:
            process.kill()
            process.wait()
            raise
        except BaseException:   # Including KeyboardInterrupt, communicate handled that.
            process.kill()
            # We don't call process.wait() as .__exit__ does that for us.
            raise
        retcode = process.wait()
        stdout = None if process.stdout is None else out
        stderr = None if process.stderr is None else err
        _finished(check, retcode, process.args, stdout, stderr)
    done = CompletedProcess(process.args, retcode, stdout, stderr)
    done._output = stdout
    done._errors = stderr
    return done


def _run_bytes(process: Popen[bytes], input: bytes | None, timeout: int | float | None, check: bool) -> CompletedProcess[bytes]:
    with process:
        try:
            out, err = process.communicate(input, timeout)
        except TimeoutExpired:
            process.kill()
            process.wait()
            raise
        except BaseException:   # Including KeyboardInterrupt, communicate handled that.
            process.kill()
            # We don't call process.wait() as .__exit__ does that for us.
            raise
        retcode = process.wait()
        stdout = None if process.stdout is None else out
        stderr = None if process.stderr is None else err
        _finished(check, retcode, process.args, stdout, stderr)
    done = CompletedProcess(process.args, retcode, stdout, stderr)
    done._output = stdout
    done._errors = stderr
    return done


def call(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
         stdin: _File = None, stdout: _File = None, stderr: _File = None, preexec_fn: int | None = None,
         close_fds: bool = True, shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None,
         universal_newlines: bool | None = None, startupinfo: int | None = None, creationflags: int = 0,
         restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None, *,
         timeout: int | float | None = None, text: bool | None = None, encoding: str | None = None,
         errors: str | None = None, user: int | None = None, group: int | None = None, extra_groups: int | None = None,
         umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> int:
    """Run command with arguments.  Wait for command to complete or
    for timeout seconds, then return the returncode attribute.

    The arguments are the same as for the Popen constructor.  Example:

    retcode = call(["ls", "-l"])
    """
    _checked(stdout, startupinfo, creationflags)
    _text_mode(encoding, errors, text, universal_newlines)
    with _snk_class_Popen_bytes(args, bufsize, executable, stdin, stdout, stderr, close_fds, shell, cwd, env, restore_signals,
                                start_new_session, pass_fds or [], umask, process_group) as p:
        try:
            return p.wait(timeout)
        except BaseException:   # Including KeyboardInterrupt, wait handled that.
            p.kill()
            # We don't call p.wait() again as p.__exit__ does that for us.
            raise


def check_call(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
               stdin: _File = None, stdout: _File = None, stderr: _File = None, preexec_fn: int | None = None,
               close_fds: bool = True, shell: bool = False, cwd: StrPath | None = None, env: dict[str,
               str] | None = None, universal_newlines: bool | None = None, startupinfo: int | None = None,
               creationflags: int = 0, restore_signals: bool = True, start_new_session: bool = False,
               pass_fds: list[int] | None = None, *, timeout: int | float | None = None, text: bool | None = None,
               encoding: str | None = None, errors: str | None = None, user: int | None = None, group: int | None = None,
               extra_groups: int | None = None, umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> int:
    """Run command with arguments.  Wait for command to complete.  If
    the exit code was zero then return, otherwise raise
    CalledProcessError.  The CalledProcessError object will have the
    return code in the returncode attribute.

    The arguments are the same as for the call function.  Example:

    check_call(["ls", "-l"])
    """
    retcode = call(args, bufsize, executable, stdin, stdout, stderr, None, close_fds, shell, cwd, env, universal_newlines, None, creationflags,
                   restore_signals, start_new_session, pass_fds, timeout=timeout, text=text, encoding=encoding, errors=errors, umask=umask,
                   process_group=process_group)
    if retcode:
        raise CalledProcessError(retcode, _command(args, shell))
    return 0


@overload
def check_output(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
                 stdin: _File = None, stderr: _File = None, preexec_fn: None = None, close_fds: bool = True,
                 shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None,
                 universal_newlines: bool | None = None, startupinfo: None = None, creationflags: int = 0,
                 restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None, *,
                 input: str | None = None, timeout: int | float | None = None, text: Literal[True],
                 encoding: str | None = None, errors: str | None = None, user: None = None, group: None = None,
                 extra_groups: None = None, umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> str: ...
@overload
def check_output(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
                 stdin: _File = None, stderr: _File = None, preexec_fn: None = None, close_fds: bool = True,
                 shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None,
                 universal_newlines: bool | None = None, startupinfo: None = None, creationflags: int = 0,
                 restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None, *,
                 input: str | None = None, timeout: int | float | None = None, text: bool | None = None, encoding: str,
                 errors: str | None = None, user: None = None, group: None = None, extra_groups: None = None,
                 umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> str: ...
@overload
def check_output(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
                 stdin: _File = None, stderr: _File = None, preexec_fn: None = None, close_fds: bool = True,
                 shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None,
                 universal_newlines: bool | None = None, startupinfo: None = None, creationflags: int = 0,
                 restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None, *,
                 input: str | None = None, timeout: int | float | None = None, text: bool | None = None,
                 encoding: str | None = None, errors: str, user: None = None, group: None = None,
                 extra_groups: None = None, umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> str: ...
@overload
def check_output(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
                 stdin: _File = None, stderr: _File = None, preexec_fn: None = None, close_fds: bool = True,
                 shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None, *,
                 universal_newlines: Literal[True], startupinfo: None = None, creationflags: int = 0,
                 restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None,
                 input: str | None = None, timeout: int | float | None = None, text: bool | None = None,
                 encoding: str | None = None, errors: str | None = None, user: None = None, group: None = None,
                 extra_groups: None = None, umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> str: ...
@overload
def check_output(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
                 stdin: _File = None, stderr: _File = None, preexec_fn: None = None, close_fds: bool = True,
                 shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None,
                 universal_newlines: None = None, startupinfo: None = None, creationflags: int = 0,
                 restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None, *,
                 input: bytes | None = None, timeout: int | float | None = None, text: None = None, encoding: None = None,
                 errors: None = None, user: None = None, group: None = None, extra_groups: None = None,
                 umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> bytes: ...
@overload
def check_output(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
                 stdin: _File = None, stderr: _File = None, preexec_fn: None = None, close_fds: bool = True,
                 shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None,
                 universal_newlines: None = None, startupinfo: None = None, creationflags: int = 0,
                 restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None, *,
                 input: bytes | None = None, timeout: int | float | None = None, text: Literal[False],
                 encoding: None = None, errors: None = None, user: None = None, group: None = None,
                 extra_groups: None = None, umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> bytes: ...
def check_output(args: _Command | os.PathLike[str], bufsize: int = -1, executable: StrPath | None = None,
                 stdin: _File = None, stderr: _File = None, preexec_fn: int | None = None, close_fds: bool = True,
                 shell: bool = False, cwd: StrPath | None = None, env: dict[str, str] | None = None,
                 universal_newlines: bool | None = None, startupinfo: int | None = None, creationflags: int = 0,
                 restore_signals: bool = True, start_new_session: bool = False, pass_fds: list[int] | None = None, *,
                 input: str | bytes | int | None = 0, timeout: int | float | None = None, text: bool | None = None,
                 encoding: str | None = None, errors: str | None = None, user: int | None = None, group: int | None = None,
                 extra_groups: int | None = None, umask: int = -1, pipesize: int = -1, process_group: int | None = None) -> str | bytes:
    r"""Run command with arguments and return its output.

    If the exit code was non-zero it raises a CalledProcessError.  The
    CalledProcessError object will have the return code in the returncode
    attribute and output in the output attribute.

    The arguments are the same as for the Popen constructor.  Example:

    >>> check_output(["ls", "-l", "/dev/null"])
    b'crw-rw-rw- 1 root root 1, 3 Oct 18  2007 /dev/null\n'

    The stdout argument is not allowed as it is used internally.
    To capture standard error in the result, use stderr=STDOUT.

    >>> check_output(["/bin/sh", "-c",
    ...               "ls -l non_existent_file ; exit 0"],
    ...              stderr=STDOUT)
    b'ls: non_existent_file: No such file or directory\n'

    There is an additional optional argument, "input", allowing you to
    pass a string to the subprocess's stdin.  If you use this argument
    you may not also use the Popen constructor's "stdin" argument, as
    it too will be used internally.  Example:

    >>> check_output(["sed", "-e", "s/foo/bar/"],
    ...              input=b"when in the course of fooman events\n")
    b'when in the course of barman events\n'

    By default, all communication is in bytes, and therefore any "input"
    should be bytes, and the return value will be bytes.  If in text mode,
    any "input" should be a string, and the return value will be a string
    decoded according to locale encoding, or by "encoding" if set. Text mode
    is triggered by setting any of text, encoding, errors or universal_newlines.
    """
    # (0: not given. An explicit None is an empty input, as CPython's, not the caller's own standard input)
    given: str | bytes | None = None
    if input is None:
        given = "" if _text_mode(encoding, errors, text, universal_newlines) else b""
    elif not isinstance(input, int):
        given = input
    if given is not None:
        if stdin is not None:
            raise ValueError("stdin and input arguments may not both be used.")
        stdin = PIPE
    stdout: _File = PIPE
    _checked(stdout, startupinfo, creationflags)
    if _text_mode(encoding, errors, text, universal_newlines):
        if isinstance(given, bytes):
            raise TypeError("input is bytes, and the files are of text")
        return _run_str(_snk_class_Popen_str(args, bufsize, executable, stdin, stdout, stderr, close_fds, shell, cwd, env, restore_signals,
                                             start_new_session, pass_fds or [], umask, process_group, encoding, errors),
                        given, timeout, True).stdout
    if isinstance(given, str):
        raise TypeError("a bytes-like object is required, not 'str'")
    return _run_bytes(_snk_class_Popen_bytes(args, bufsize, executable, stdin, stdout, stderr, close_fds, shell, cwd, env, restore_signals,
                                             start_new_session, pass_fds or [], umask, process_group),
                      given, timeout, True).stdout


def getstatusoutput(cmd: _Command, *, encoding: str | None = None, errors: str | None = None) -> tuple[int, str]:
    """Return (exitcode, output) of executing cmd in a shell.

    Execute the string 'cmd' in a shell with 'check_output' and
    return a 2-tuple (status, output). The locale encoding is used
    to decode the output and process newlines.

    A trailing newline is stripped from the output.
    The exit status for the command can be interpreted
    according to the rules for the function 'wait'. Example:

    >>> import subprocess
    >>> subprocess.getstatusoutput('ls /bin/ls')
    (0, '/bin/ls')
    >>> subprocess.getstatusoutput('cat /bin/junk')
    (1, 'cat: /bin/junk: No such file or directory')
    >>> subprocess.getstatusoutput('/bin/junk')
    (127, 'sh: /bin/junk: not found')
    >>> subprocess.getstatusoutput('/bin/kill $$')
    (-15, '')
    """
    with _snk_new_Popen(cmd, shell=True, stdout=PIPE, stderr=STDOUT, text=True, encoding=encoding, errors=errors) as p:
        try:
            data, _ = p.communicate()
        except BaseException:
            p.kill()
            raise
        exitcode = p.wait()
    if data[-1:] == "\n":
        data = data[:-1]
    return exitcode, data


def getoutput(cmd: _Command, *, encoding: str | None = None, errors: str | None = None) -> str:
    """Return output (stdout or stderr) of executing cmd in a shell.

    Like getstatusoutput(), except the exit status is ignored and the return
    value is a string containing the command's output.  Example:

    >>> import subprocess
    >>> subprocess.getoutput('ls /bin/ls')
    '/bin/ls'
    """
    return getstatusoutput(cmd, encoding=encoding, errors=errors)[1]


# (a call by dynamic code that has the class as a value, whose arguments are Anys: stdlib/_dyn_subprocess.py)
def _snk_given_command(args: Any) -> str | list[str]:
    if isinstance(args, str):
        return args
    names: list[str] = []
    if isinstance(args, list):
        for a in args:
            if isinstance(a, str):
                names.append(a)
    return names


def _snk_given_env(x: Any) -> dict[str, str] | None:
    if x is None:
        return None
    given: dict[str, str] = {}
    if isinstance(x, dict):
        for k, v in x.items():
            if isinstance(k, str) and isinstance(v, str):
                given[k] = v
    return given


def _snk_given_file(x: Any) -> int | io.IOBase | None:
    if x is None:
        return None
    if isinstance(x, int):
        return x
    if isinstance(x, io.IOBase):
        return x
    raise TypeError("stdin, stdout and stderr are each PIPE, DEVNULL, STDOUT, a file descriptor, a file or None")


def _snk_given_bytes(args: Any, bufsize: int, executable: str | None, stdin: Any, stdout: Any, stderr: Any, close_fds: bool, shell: bool, cwd: str | None,
                  env: Any, restore_signals: bool, start_new_session: bool, pass_fds: list[int], umask: int,
                  process_group: int | None) -> _snk_class_Popen_bytes:
    return _snk_class_Popen_bytes(_snk_given_command(args), bufsize, executable, _snk_given_file(stdin), _snk_given_file(stdout), _snk_given_file(stderr), close_fds, shell,
                                             cwd, _snk_given_env(env), restore_signals, start_new_session, pass_fds, umask, process_group)


def _snk_given_text(args: Any, bufsize: int, executable: str | None, stdin: Any, stdout: Any, stderr: Any, close_fds: bool, shell: bool, cwd: str | None,
                 env: Any, restore_signals: bool, start_new_session: bool, pass_fds: list[int], umask: int,
                 process_group: int | None, encoding: str | None, errors: str | None) -> _snk_class_Popen_str:
    return _snk_class_Popen_str(_snk_given_command(args), bufsize, executable, _snk_given_file(stdin), _snk_given_file(stdout), _snk_given_file(stderr), close_fds, shell,
                                           cwd, _snk_given_env(env), restore_signals, start_new_session, pass_fds, umask, process_group, encoding, errors)


def _snk_given_output(x: Any) -> str | bytes | None:
    if isinstance(x, str):
        return x
    if isinstance(x, bytes):
        return x
    return None


# ([command], [shown]: what dynamic code gave, and its text)
def _snk_given_failed(returncode: int, args: Any, stdout: Any, stderr: Any, command: Any, shown: str) -> CalledProcessError:
    e = CalledProcessError(returncode, _snk_given_command(args), _snk_given_output(stdout), _snk_given_output(stderr))
    e._given_cmd = command
    e._shown = shown
    return e


def _snk_given_expired(e: TimeoutExpired, command: Any, shown: str) -> None:
    e._given_cmd = command
    e._shown = shown
