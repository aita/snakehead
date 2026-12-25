# SPDX-License-Identifier: MIT
"""os.pread() and os.pwrite(): at an offset, the descriptor's own position left where it is; their errors. (POSIX: on
Windows neither CPython nor Snakehead has them, and the program says so.)"""
from __future__ import annotations

import errno
import os
import sys
from collections.abc import Callable

PATH = os.path.join("build", "os_pread.bin")


def shown(name: str, call: Callable[[], bytes | int]) -> None:
    try:
        print(name, call())
    except OSError as e:
        print(name, "OSError", e.errno, e)


def main() -> None:
    os.makedirs("build", exist_ok=True)
    fd = os.open(PATH, os.O_RDWR | os.O_CREAT | os.O_TRUNC, 0o600)
    print(os.write(fd, b"0123456789"), os.lseek(fd, 3, os.SEEK_SET))
    shown("some", lambda: os.pread(fd, 4, 2))
    shown("past the end", lambda: os.pread(fd, 100, 7))
    shown("at the end", lambda: os.pread(fd, 5, 10))
    shown("none", lambda: os.pread(fd, 0, 0))
    shown("write", lambda: os.pwrite(fd, b"ab\0cd", 1))
    shown("write nothing", lambda: os.pwrite(fd, b"", 1))
    shown("write past the end", lambda: os.pwrite(fd, b"Z", 12))
    print("position", os.lseek(fd, 0, os.SEEK_CUR), os.read(fd, 100))
    print(os.pread(fd, 1 << 20, 0))
    shown("negative length", lambda: os.pread(fd, -1, 0))
    shown("negative length of read", lambda: os.read(fd, -1))
    shown("negative offset", lambda: os.pread(fd, 1, -1))
    shown("write at a negative offset", lambda: os.pwrite(fd, b"x", -1))
    big = bytes(range(256)) * 4096
    print(os.pwrite(fd, big, 5) == len(big), os.pread(fd, len(big), 5) == big)
    os.close(fd)
    shown("closed", lambda: os.pread(fd, 1, 0))
    shown("write closed", lambda: os.pwrite(fd, b"x", 0))
    r, w = os.pipe()
    try:
        os.pread(r, 1, 0)
    except OSError as e:
        print("a pipe", e.errno == errno.ESPIPE)   # (its text is the C library's)
    os.close(r)
    os.close(w)
    os.remove(PATH)


if __name__ == "__main__" and sys.platform != "win32":
    main()
