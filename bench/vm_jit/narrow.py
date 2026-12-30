# SPDX-License-Identifier: MIT
"""Loops over lists of fixed-width items, whose kind the bytecode names (docs/design/jit.md, 5)."""

import sys
import time

from snakehead import f32, i32, u8


def bytes_blur(n: int) -> int:
    a = [u8((i * 31) % 256) for i in range(4096)]
    b = [u8(0) for _ in range(4096)]
    for _ in range(n):
        for i in range(1, 4095):
            b[i] = u8((int(a[i - 1]) + int(a[i]) * 2 + int(a[i + 1])) // 4)
        a, b = b, a
    return int(a[100]) + int(a[2000])


def total32(n: int) -> int:
    xs = [i32(i % 1000) for i in range(4096)]
    t = 0
    for _ in range(n):
        for i in range(len(xs)):
            t += int(xs[i])
    return t


def scaled32(n: int) -> float:
    xs = [f32(i * 0.5) for i in range(4096)]
    t = 0.0
    for _ in range(n):
        for i in range(len(xs)):
            t += float(xs[i]) * 0.25
    return t


def appended(n: int) -> int:
    t = 0
    for _ in range(n):
        xs: list[u8] = []
        one = u8(1)
        for _ in range(4096):
            xs.append(one)
        t += len(xs)
    return t


def main() -> None:
    k = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    t = time.perf_counter()
    print(bytes_blur(60 * k))
    print(f"part bytes_blur: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(total32(100 * k))
    print(f"part total32: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(scaled32(100 * k))
    print(f"part scaled32: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(appended(100 * k))
    print(f"part appended: {time.perf_counter() - t:.4f} s", file=sys.stderr)


main()
