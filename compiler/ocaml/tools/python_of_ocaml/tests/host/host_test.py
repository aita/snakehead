# SPDX-License-Identifier: MIT
"""host_unix.py, compiled and under CPython: files, processes, pipes, signals. Prints what tests/host/host_test.expected has."""
from __future__ import annotations

import os
import sys

import ocaml_rt
from host import host_unix as u
from ocaml_rt import Cons, SysError, of_array


def files(top: bytes) -> None:
    d = top
    u.mkdir(d, 0o755)
    try:
        u.mkdir(d, 0o755)
    except u.Unix_error as e:
        print("mkdir twice", u.error_message(e.a0).decode())
    f = u.openfile(d + b"/f", of_array([u.Open_flag.O_WRONLY, u.Open_flag.O_CREAT, u.Open_flag.O_TRUNC]), 0o600)
    print("written", u.write_substring(f, b"xhellox", 1, 5))
    u.close(f)
    s = u.stat(d + b"/f")
    print("size", s.st_size)
    u.symlink(d + b"/f", d + b"/l")
    print("link", u.realpath(d + b"/l") == u.realpath(d + b"/f"))
    f = u.openfile(d + b"/l", of_array([u.Open_flag.O_CLOEXEC]), 0)
    b = bytearray(10)
    print("read", u.read(f, b, 2, 8))
    print("what", bytes(b))
    u.close(f)
    u.unlink(d + b"/l")
    u.unlink(d + b"/f")
    u.rmdir(d)
    try:
        u.stat(d)
    except u.Unix_error as e:
        print("gone", u.error_message(e.a0).decode())


def processes() -> None:
    r, w = u.pipe()
    args: list[bytes] = [b"sh", b"-c", b"echo out; exit 3"]
    pid = u.create_process(b"sh", args, 0, w, 2)
    u.close(w)
    _, status = u.waitpid(None, pid)
    print("status", status.a0 if isinstance(status, u.WEXITED) else -1)
    b = bytearray(20)
    print("read", u.read(r, b, 0, 20))
    print("what", bytes(b))
    u.close(r)


def signals() -> None:
    came: list[int] = []

    def on(n: int) -> None:
        came.append(n)

    u.signal(u.sigterm, u.Signal_handle(on))
    u.kill(u.getpid(), u.sigterm)
    u.signals()
    print("came", len(came))


def deep(n: int) -> int:
    return 0 if n == 0 else deep(n - 1) + 1


def main() -> None:
    sys.setrecursionlimit(3_000_000)
    print("deep", deep(1_000_000 if u.executable_name().endswith(b"host_test") else 1000) >= 1000)
    print("own file", ocaml_rt.sys_file_exists(u.executable_name()))
    files(ocaml_rt.filename_get_temp_dir_name() + b"/host_test_" + str(os.getpid()).encode())
    processes()
    signals()


main()
