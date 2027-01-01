# SPDX-License-Identifier: MIT
"""The compiler's Host_unix (compiler/ocaml/src/host/host_unix.ml) in Python: the same types and functions, over `os` and the
few of snk_os (host/snk_os.hpp; under CPython host/snk_os.py). python_of_ocaml gives it in place of the OCaml's.

A signal that the program handles is kept by the system's side until a call that waits here ends by it, or the next call of
this module is made: its handler, a function of the program's, runs then."""
from __future__ import annotations

import errno
import os
import stat as stat_
import sys
import time
from collections.abc import Callable
from dataclasses import dataclass
from enum import Enum

import ocaml_rt
from ocaml_rt import Cons, SysError
from snk_os import console_raw as _console_raw, console_read as _console_read, console_restore as _console_restore, console_signals as _console_signals, console_utf8 as _console_utf8, console_wait as _console_wait, dup2 as _dup2, executable as _executable, keep_terminal as _keep_terminal, kill as _kill, lock as _lock, next_signal as _next_signal, raw_terminal as _raw_terminal, readable as _readable, restore_terminal as _restore_terminal, set_nonblock as _set_nonblock, set_signal as _set_signal, signal_number as _signal_number, spawn as _spawn, tell_end as _tell_end, terminal_size as _terminal_size, vm_inside as _vm_inside, wait as _wait, wait_any as _wait_any


@dataclass(slots=True, frozen=True)
class EACCES:
    pass


EACCES_ = EACCES()


@dataclass(slots=True, frozen=True)
class EAGAIN:
    pass


EAGAIN_ = EAGAIN()


@dataclass(slots=True, frozen=True)
class EEXIST:
    pass


EEXIST_ = EEXIST()


@dataclass(slots=True, frozen=True)
class EINTR:
    pass


EINTR_ = EINTR()


@dataclass(slots=True, frozen=True)
class EINVAL:
    pass


EINVAL_ = EINVAL()


@dataclass(slots=True, frozen=True)
class EIO:
    pass


EIO_ = EIO()


@dataclass(slots=True, frozen=True)
class ENOENT:
    pass


ENOENT_ = ENOENT()


@dataclass(slots=True, frozen=True)
class ENOLCK:
    pass


ENOLCK_ = ENOLCK()


@dataclass(slots=True, frozen=True)
class ENOSYS:
    pass


ENOSYS_ = ENOSYS()


@dataclass(slots=True, frozen=True)
class EOPNOTSUPP:
    pass


EOPNOTSUPP_ = EOPNOTSUPP()


@dataclass(slots=True, frozen=True)
class EWOULDBLOCK:
    pass


EWOULDBLOCK_ = EWOULDBLOCK()


@dataclass(slots=True, frozen=True)
class Other:
    a0: bytes


type Error = EACCES | EAGAIN | EEXIST | EINTR | EINVAL | EIO | ENOENT | ENOLCK | ENOSYS | EOPNOTSUPP | EWOULDBLOCK | Other


class Unix_error(Exception):
    def __init__(
        self,
        a0: EACCES | EAGAIN | EEXIST | EINTR | EINVAL | EIO | ENOENT | ENOLCK | ENOSYS | EOPNOTSUPP | EWOULDBLOCK | Other,
        a1: bytes,
        a2: bytes,
    ) -> None:
        super().__init__()
        self.a0 = a0
        self.a1 = a1
        self.a2 = a2


type File_descr = int


@dataclass(slots=True, frozen=True)
class WEXITED:
    a0: int


@dataclass(slots=True, frozen=True)
class WSIGNALED:
    a0: int


@dataclass(slots=True, frozen=True)
class WSTOPPED:
    a0: int


type Process_status = WEXITED | WSIGNALED | WSTOPPED


class File_kind(Enum):
    S_REG = 0
    S_DIR = 1
    S_CHR = 2
    S_BLK = 3
    S_LNK = 4
    S_FIFO = 5
    S_SOCK = 6


@dataclass(slots=True, frozen=True)
class Stats:
    st_dev: int
    st_ino: int
    st_kind: File_kind
    st_size: int
    st_mtime: float
    st_ctime: float


class Open_flag(Enum):
    O_RDWR = 0
    O_WRONLY = 1
    O_CREAT = 2
    O_TRUNC = 3
    O_APPEND = 4
    O_CLOEXEC = 5


class Lock_command(Enum):
    F_LOCK = 0
    F_TLOCK = 1


class Access_permission(Enum):
    W_OK = 0
    X_OK = 1


@dataclass(slots=True, frozen=True)
class Signal_default:
    pass


Signal_default_ = Signal_default()


@dataclass(slots=True, frozen=True)
class Signal_ignore:
    pass


Signal_ignore_ = Signal_ignore()


@dataclass(slots=True, frozen=True)
class Signal_handle:
    a0: Callable[[int], None]


type Signal_behavior = Signal_default | Signal_ignore | Signal_handle


_CODES: dict[int, Error] = {
    errno.EACCES: EACCES_, errno.EAGAIN: EAGAIN_, errno.EEXIST: EEXIST_, errno.EINTR: EINTR_, errno.EINVAL: EINVAL_, errno.EIO: EIO_,
    errno.ENOENT: ENOENT_, errno.ENOLCK: ENOLCK_, errno.ENOSYS: ENOSYS_, errno.EOPNOTSUPP: EOPNOTSUPP_,
}


def _text(b: bytes) -> str:
    return b.decode("utf-8", "surrogateescape")


def _path(s: str) -> bytes:
    return s.encode("utf-8", "surrogateescape")


def _failed(code: int, what: bytes, of: bytes) -> Unix_error:
    e = _CODES.get(code)
    return Unix_error(e if e is not None else Other(os.strerror(code).encode()), what, of)


def _of(e: OSError, what: bytes, path: bytes) -> Unix_error:
    n = e.errno
    return _failed(n if n is not None else errno.EIO, what, path)


# What a result of snk_os says: an error, or the result
def _checked(r: int, what: bytes, of: bytes) -> int:
    if r < 0:
        signals()
        raise _failed(-r, what, of)
    return r


def error_message(e: Error) -> bytes:
    if isinstance(e, Other):
        return e.a0
    for code, known in _CODES.items():
        if known == e:
            return os.strerror(code).encode()
    return os.strerror(errno.EAGAIN).encode()


# -- files

stdin = 0
stdout = 1
stderr = 2


def _stats(s: os.stat_result) -> Stats:
    m = s.st_mode
    kind = File_kind.S_REG
    if stat_.S_ISDIR(m):
        kind = File_kind.S_DIR
    elif stat_.S_ISLNK(m):
        kind = File_kind.S_LNK
    elif stat_.S_ISCHR(m):
        kind = File_kind.S_CHR
    elif stat_.S_ISBLK(m):
        kind = File_kind.S_BLK
    elif stat_.S_ISFIFO(m):
        kind = File_kind.S_FIFO
    elif stat_.S_ISSOCK(m):
        kind = File_kind.S_SOCK
    return Stats(s.st_dev, s.st_ino, kind, s.st_size, s.st_mtime, s.st_ctime)


def stat(path: bytes) -> Stats:
    try:
        return _stats(os.stat(_text(path)))
    except OSError as e:
        raise _of(e, b"stat", path)


def lstat(path: bytes) -> Stats:
    try:
        return _stats(os.lstat(_text(path)))
    except OSError as e:
        raise _of(e, b"lstat", path)


def fstat(fd: int) -> Stats:
    try:
        return _stats(os.fstat(fd))
    except OSError as e:
        raise _of(e, b"fstat", b"")


def realpath(path: bytes) -> bytes:
    try:
        return _path(os.path.realpath(_text(path), strict=True))
    except OSError as e:
        raise _of(e, b"realpath", path)


def mkdir(path: bytes, mode: int) -> None:
    try:
        os.mkdir(_text(path), mode)
    except OSError as e:
        raise _of(e, b"mkdir", path)


def rmdir(path: bytes) -> None:
    try:
        os.rmdir(_text(path))
    except OSError as e:
        raise _of(e, b"rmdir", path)


def unlink(path: bytes) -> None:
    try:
        os.unlink(_text(path))
    except OSError as e:
        raise _of(e, b"unlink", path)


def symlink(target: bytes, path: bytes) -> None:
    try:
        os.symlink(_text(target), _text(path))
    except OSError as e:
        raise _of(e, b"symlink", path)


def chmod(path: bytes, mode: int) -> None:
    try:
        os.chmod(_text(path), mode)
    except OSError as e:
        raise _of(e, b"chmod", path)


def access(path: bytes, how: Cons[Access_permission] | None) -> None:
    mode = 0
    while how is not None:
        mode |= os.W_OK if how.head == Access_permission.W_OK else os.X_OK
        how = how.tail
    if not os.access(_text(path), mode):
        raise _failed(errno.EACCES if os.path.exists(_text(path)) else errno.ENOENT, b"access", path)


def openfile(path: bytes, flags: Cons[Open_flag] | None, mode: int) -> int:
    f = 0
    while flags is not None:
        match flags.head:
            case Open_flag.O_RDWR:
                f |= os.O_RDWR
            case Open_flag.O_WRONLY:
                f |= os.O_WRONLY
            case Open_flag.O_CREAT:
                f |= os.O_CREAT
            case Open_flag.O_TRUNC:
                f |= os.O_TRUNC
            case Open_flag.O_APPEND:
                f |= os.O_APPEND
            case Open_flag.O_CLOEXEC:   # (as every file that Python opens)
                pass
        flags = flags.tail
    try:
        return os.open(_text(path), f, mode)
    except OSError as e:
        raise _of(e, b"open", path)


def close(fd: int) -> None:
    try:
        os.close(fd)
    except OSError as e:
        raise _of(e, b"close", b"")


# (a call that a kept signal ends is begun again by `os`, once the signals' functions have run: a REPL's Ctrl-C raises there)
def read(fd: int, b: bytearray, at: int, n: int) -> int:
    signals()
    while True:
        r = _readable(fd, 0.25)
        signals()
        if r != 0:
            break
    try:
        got = os.read(fd, n)
    except OSError as e:
        raise _of(e, b"read", b"")
    for i in range(len(got)):
        b[at + i] = got[i]
    return len(got)


# -- the program's input by lines: a signal that comes while one is waited for has its function run, as OCaml's does

_typed = bytearray()   # what was read and not given yet, from _given on
_given = ocaml_rt.Ref(0)


def _more() -> bool:
    """Reads what has come; False at the end"""
    if _given.v > 0:
        del _typed[:_given.v]
        _given.v = 0
    signals()
    while True:
        r = _readable(0, 0.25)
        signals()
        if r != 0:
            break
    got = os.read(0, 65536)
    _typed.extend(got)
    return len(got) > 0


def stdin_line() -> ocaml_rt.Some[bytes] | None:
    end = _typed.find(b"\n", _given.v)
    while end < 0:
        if not _more():
            if len(_typed) == 0:
                return None
            _given.v = len(_typed)
            return ocaml_rt.Some(bytes(_typed))
        end = _typed.find(b"\n")
    line = bytes(_typed[_given.v:end])
    _given.v = end + 1
    return ocaml_rt.Some(line[:-1] if ocaml_rt.sys_win32() and line.endswith(b"\r") else line)


def stdin_all() -> bytes:
    while _more():
        pass
    _given.v = len(_typed)
    return bytes(_typed)


def write_substring(fd: int, s: bytes, at: int, n: int) -> int:
    try:
        return os.write(fd, s[at:at + n])
    except OSError as e:
        raise _of(e, b"write", b"")


def dup(fd: int) -> int:
    try:
        return os.dup(fd)
    except OSError as e:
        raise _of(e, b"dup", b"")


def dup2(fd: int, as_: int) -> None:
    _checked(_dup2(fd, as_), b"dup2", b"")


def fsync(fd: int) -> None:
    try:
        os.fsync(fd)
    except OSError as e:
        raise _of(e, b"fsync", b"")


def lockf(fd: int, how: Lock_command, size: int) -> None:
    _checked(_lock(fd, how == Lock_command.F_LOCK), b"lockf", b"")


def pipe() -> tuple[int, int]:
    try:
        return os.pipe()
    except OSError as e:
        raise _of(e, b"pipe", b"")


def set_nonblock(fd: int) -> None:
    _checked(_set_nonblock(fd), b"set_nonblock", b"")


def readable(fd: int, seconds: float) -> bool:
    return _checked(_readable(fd, seconds), b"select", b"") > 0


# -- processes


def getpid() -> int:
    return os.getpid()


def gettimeofday() -> float:
    return time.time()


def environment() -> list[bytes]:
    return [_path(k) + b"=" + _path(v) for k, v in os.environ.items()]


def putenv(name: bytes, value: bytes) -> None:
    os.environ[_text(name)] = _text(value)


def _joined(l: list[bytes]) -> str:
    return b"".join([x + b"\0" for x in l]).decode("latin-1")


def create_process_env(prog: bytes, args: list[bytes], env: list[bytes], input: int, output: int, errors: int) -> int:
    sys.stdout.flush()
    sys.stderr.flush()
    return _checked(_spawn(prog.decode("latin-1"), _joined(args), _joined(env), input, output, errors), b"create_process", prog)


def create_process(prog: bytes, args: list[bytes], input: int, output: int, errors: int) -> int:
    return create_process_env(prog, args, environment(), input, output, errors)


class Wait_flag(Enum):
    WNOHANG = 0


def waitpid(flags: Cons[Wait_flag] | None, pid: int) -> tuple[int, Process_status]:
    if pid == -1 and flags is None:
        return wait()
    r = _checked(_wait(pid, flags is None), b"waitpid", b"")
    if r == 0:
        return (0, WEXITED(0))
    return (pid, WEXITED(r // 256) if r % 256 == 1 else WSIGNALED(r // 256))


# The first child to end
def wait() -> tuple[int, Process_status]:
    r = _checked(_wait_any(), b"wait", b"")
    status = r % 65536
    return (r // 65536, WEXITED(status // 256) if status % 256 == 1 else WSIGNALED(status // 256))


def tell_end(pid: int, fd: int) -> None:
    _tell_end(pid, fd)


def open_shell(command: bytes) -> tuple[int, int, int]:
    out_r, out_w = pipe()
    in_r, in_w = pipe()
    shell = [b"cmd.exe", b"/c", command] if ocaml_rt.sys_win32() else [b"/bin/sh", b"-c", command]
    pid = create_process(shell[0], shell, in_r, out_w, 2)
    close(in_r)
    close(out_w)
    return (pid, out_r, in_w)


def random_bits() -> int:
    return ocaml_rt.random_bits()


def vm_inside() -> bool:
    return _vm_inside()


def executable_name() -> bytes:
    return _executable().encode("latin-1")


def processors() -> int:
    n = os.cpu_count()
    return n if n is not None else 1


# -- signals

sigint = _signal_number("SIGINT")
sigterm = _signal_number("SIGTERM")
sighup = _signal_number("SIGHUP")
sigkill = _signal_number("SIGKILL")
sigtstp = _signal_number("SIGTSTP")

_handlers: dict[int, Callable[[int], None]] = {}


# The functions of the signals that came, run now
def signals() -> None:
    while True:
        s = _next_signal()
        if s == 0:
            return
        if s in _handlers:
            _handlers[s](s)


def kill(pid: int, s: int) -> None:
    _checked(_kill(pid, s), b"kill", b"")
    signals()


def signal(s: int, f: Signal_behavior) -> Signal_behavior:
    action = 2 if isinstance(f, Signal_handle) else 1 if isinstance(f, Signal_ignore) else 0
    was = _set_signal(s, action) if s != 0 else -errno.EINVAL
    if was < 0:
        raise SysError(os.strerror(-was).encode())
    before: Signal_behavior = Signal_ignore_ if was == 1 else Signal_handle(_handlers[s]) if was == 2 and s in _handlers else Signal_default_
    if isinstance(f, Signal_handle):
        _handlers[s] = f.a0
    return before


def set_signal(s: int, f: Signal_behavior) -> None:
    signal(s, f)


# -- the terminal


def terminal_size() -> tuple[int, int]:
    n = _terminal_size()
    return (n // 1000, n % 1000)


def sigwinch() -> int:
    return _signal_number("SIGWINCH")


def isatty(fd: int) -> bool:
    return os.isatty(fd)


def keep_terminal() -> bool:
    return _keep_terminal()


def raw_terminal(signals: bool) -> None:
    _raw_terminal(signals)


def restore_terminal() -> None:
    _restore_terminal()


def console_raw() -> bool:
    return _console_raw()


def console_restore() -> None:
    _console_restore()


def console_wait(ms: int) -> bool:
    return _console_wait(ms)


def console_read() -> bytes:
    return _console_read().encode("latin-1")


def console_signals(on: bool) -> None:
    _console_signals(on)


def console_utf8(on: bool) -> None:
    _console_utf8(on)
