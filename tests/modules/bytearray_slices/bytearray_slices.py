# SPDX-License-Identifier: MIT
"""Slices of a bytearray assigned: of the same length, shorter, longer, from a view of itself, with a step."""

import io
import os
import random
import tempfile


def every(size: int) -> None:
    base = bytes(range(1, size + 1))
    total = 0
    for lo in range(-size - 1, size + 2):
        for hi in range(-size - 1, size + 2):
            for n in range(5):
                b = bytearray(base)
                new = b"abcde"[:n]
                b[lo:hi] = new
                first, stop, _ = slice(lo, hi).indices(size)
                assert b == base[:first] + new + base[max(first, stop) :]
                total += len(b)
    print("every", size, total)


def views() -> None:
    b = bytearray(b"0123456789")
    with memoryview(b) as m:
        b[2:6] = m[0:4]
        print(b)
        b[0:4] = m[2:6]
        print(b)
        b[::2] = m[0:5]
        print(b)
    b[3:3] = b
    print(b, len(b))
    b[1:-1] = b[::-1]
    print(b, len(b))
    b[:] = b""
    print(b, len(b))
    b[5:] = b"xyz"
    print(b)


def steps() -> None:
    b = bytearray(b"0123456789")
    b[::-3] = b"abcd"
    print(b)
    try:
        b[::3] = b"abc"
    except ValueError as e:
        print("ValueError", e)
    b[7:2] = b"--"
    print(b)


def large() -> None:
    r = random.Random(7)
    b = bytearray(200_000)
    same = bytes(b)
    for k in range(300):
        at = r.randrange(len(b))
        old = r.randrange(5000)
        new = bytes([k % 256]) * r.choice([old, r.randrange(5000)])
        old = min(old, len(b) - at)
        b[at : at + old] = new
        same = same[:at] + new + same[at + old :]
        assert len(b) == len(same)
    print("large", b == same, len(b), sum(list(b)))


def into() -> None:
    data = bytes(range(256)) * 40
    with tempfile.TemporaryDirectory() as d:
        name = os.path.join(d, "data")
        with open(name, "wb") as g:
            g.write(data)
        for size, room in (
            (700, 1000),
            (1000, 700),
            (0, 100),
            (1, 7),
            (20000, 300),
            (10240, 16384),
            (4096, 131072),
        ):
            buf = bytearray(size)
            out = b""
            with io.BufferedReader(io.FileIO(name), room) as f:
                first = f.read(3)
                while n := f.readinto(buf):
                    out += buf[:n]
                print("readinto", size, room, first + out == data, len(buf), f.tell())


every(4)
every(7)
views()
steps()
large()
into()
