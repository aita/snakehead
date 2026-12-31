# SPDX-License-Identifier: MIT
"""Reads of a file that grows or is moved in between, whose size the reader has seen before."""

import os
import tempfile


def fill(path: str, n: int, how: str = "wb") -> None:
    with open(path, "wb") if how == "wb" else open(path, "ab") as f:
        f.write((bytes(range(251)) * (n // 251 + 1))[:n])


def look(path: str, size: int, first: int, change: int, step: int) -> str:
    fill(path, size)
    out: list[int] = []
    with open(path, "rb") as f:
        out.append(len(f.read(first)))
        if change > 0:
            fill(path, change, "ab")
        while True:
            chunk = f.read(step)
            if not chunk:
                break
            out.append(len(chunk))
        out.append(f.tell())
        f.seek(5)
        rest = f.read()
        out.append(len(rest))
        out.append(sum([rest[i] for i in range(0, len(rest), 5003)]) % 1000)
        fill(path, 20000, "ab")
        out.append(len(f.read()))
        out.append(len(f.read()))
    return f"{sum(out[:-5])} {out[-5:]}"


with tempfile.TemporaryDirectory() as d:
    path = os.path.join(d, "x")
    for size in (0, 10, 16384, 60000, 131072, 300000):
        for first in (0, 1, 4096, 100000):
            for change in (0, 70000):
                print(size, first, change, look(path, size, first, change, 50000))
    fill(path, 90000)
    with open(path, "rb", buffering=0) as g:
        fd = g.fileno()
        a = len(g.read(20000))
        os.lseek(fd, 0, 0)
        print(a, len(g.read(100000)), len(g.read(100000)))
        g.seek(10)
        print(len(g.read()), g.tell())
        buffer = bytearray(30000)
        g.seek(80000)
        print(g.readinto(buffer), g.readinto(buffer))
    with open(path, "r+b") as h:
        print(len(h.read(30000)))
        h.write(b"new")
        h.seek(0)
        print(len(h.read()), h.tell())
