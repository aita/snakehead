# SPDX-License-Identifier: MIT
"""What the compiler translated to Python asks of the system beside what `os` has, under CPython: snk_os.hpp, which says what
each function gives, is the same for the compiled one."""
from __future__ import annotations

import errno
import fcntl
import os
import select
import signal
import struct
import sys
import termios
import threading
import time

_SIGNALS = {n: int(getattr(signal, n, 0)) for n in ("SIGINT", "SIGTERM", "SIGHUP", "SIGKILL", "SIGTSTP", "SIGWINCH")}
_came: list[int] = []
_kept: list[object] = []


def _bytes(text: str) -> list[bytes]:
    return text.encode("latin-1").split(b"\0")[:-1]


def vm_inside() -> bool:
    return False


def executable() -> str:
    return os.fsencode(os.path.realpath(sys.argv[0])).decode("latin-1")


def spawn(program: str, arguments: str, environment: str, input: int, output: int, errors: int) -> int:
    args = _bytes(arguments)
    env = dict(e.split(b"=", 1) for e in _bytes(environment) if b"=" in e)
    aside = [fcntl.fcntl(fd, fcntl.F_DUPFD_CLOEXEC, 3) for fd in (input, output, errors)]
    try:
        return os.posix_spawnp(program.encode("latin-1"), args, env, file_actions=[(os.POSIX_SPAWN_DUP2, fd, k) for k, fd in enumerate(aside)])
    except OSError as e:
        return -(e.errno or errno.EINVAL)
    finally:
        for fd in aside:
            os.close(fd)


def wait(process: int, block: bool) -> int:
    try:
        pid, status = os.waitpid(process, 0 if block else os.WNOHANG)
    except OSError as e:
        return -(e.errno or errno.EINVAL)
    if pid == 0:
        return 0
    return 1 + 256 * os.WEXITSTATUS(status) if os.WIFEXITED(status) else 2 + 256 * os.WTERMSIG(status)


def wait_any() -> int:
    try:
        pid, status = os.wait()
    except OSError as e:
        return -(e.errno or errno.EINVAL)
    return 65536 * pid + (1 + 256 * os.WEXITSTATUS(status) if os.WIFEXITED(status) else 2 + 256 * os.WTERMSIG(status))


def dup2(file: int, as_: int) -> int:
    try:
        os.dup2(file, as_)
    except OSError as e:
        return -(e.errno or errno.EINVAL)
    return 0


def tell_end(process: int, to: int) -> None:
    def told() -> None:
        r = wait(process, True)
        line = f"{process} {r // 256 if r > 0 and r % 256 == 1 else 255} {int(time.time() * 1e6)}"
        os.write(to, line.ljust(32).encode())
    threading.Thread(target=told, daemon=True).start()


def kill(process: int, signal: int) -> int:
    try:
        os.kill(process, signal)
    except OSError as e:
        return -(e.errno or errno.EINVAL)
    return 0


def signal_number(name: str) -> int:
    return _SIGNALS[name]


def set_signal(signal_: int, action: int) -> int:
    def keep(s: int, _: object) -> None:
        _came.append(s)
    keep.kept = True  # type: ignore[attr-defined]
    try:
        was = signal.signal(signal_, signal.SIG_DFL if action == 0 else signal.SIG_IGN if action == 1 else keep)
    except (OSError, ValueError):
        return -errno.EINVAL
    return 1 if was == signal.SIG_IGN else 2 if hasattr(was, "kept") else 0


def next_signal() -> int:
    return _came.pop(0) if _came else 0


def lock(file: int, wait: bool) -> int:
    try:
        fcntl.lockf(file, fcntl.LOCK_EX if wait else fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError as e:
        return -(e.errno or errno.EINVAL)
    return 0


def set_nonblock(file: int) -> int:
    os.set_blocking(file, False)
    return 0


def readable(file: int, seconds: float) -> int:
    return 1 if select.select([file], [], [], seconds)[0] else 0


def terminal_size() -> int:
    try:
        rows, cols, _, _ = struct.unpack("HHHH", fcntl.ioctl(1, termios.TIOCGWINSZ, bytes(8)))
    except OSError:
        return 0
    return 1000 * rows + cols


def keep_terminal() -> bool:
    try:
        _kept[:] = termios.tcgetattr(0)
    except termios.error:
        return False
    return True


def raw_terminal(signals: bool) -> None:
    t = termios.tcgetattr(0)
    t[3] &= ~(termios.ICANON | termios.ECHO | termios.ISIG)
    if signals:
        t[3] |= termios.ISIG
    t[0] &= ~(termios.IXON | termios.ICRNL)
    t[6][termios.VMIN], t[6][termios.VTIME] = 1, 0
    termios.tcsetattr(0, termios.TCSADRAIN, t)


def restore_terminal() -> None:
    termios.tcsetattr(0, termios.TCSADRAIN, _kept)  # type: ignore[arg-type]


def console_raw() -> bool:
    return False


def console_restore() -> None:
    pass


def console_wait(milliseconds: int) -> bool:
    return False


def console_read() -> str:
    return ""


def console_signals(on: bool) -> None:
    pass


def console_utf8(on: bool) -> None:
    pass
