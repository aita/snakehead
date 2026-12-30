# SPDX-License-Identifier: MIT
"""Arithmetic of fixed-width ints and floats, and strs compared, for the experiment with typed instructions (docs/design/typed-ops.md)."""
import sys
import time

from snakehead import f32, i32, u8, u32


def fnv(n: int) -> int:
    h = u32(2166136261)
    for i in range(n):
        h = (h ^ u32(i & 255)) * u32(16777619)
    return int(h)


def xorshift(n: int) -> int:
    x = u32(2463534242)
    t = u32(0)
    for _ in range(n):
        x = x ^ (x << 13)
        x = x ^ (x >> 17)
        x = x ^ (x << 5)
        t = t + x
    return int(t)


def blur(n: int) -> int:
    a = [u8((i * 31) % 256) for i in range(4096)]
    b = [u8(0) for _ in range(4096)]
    for _ in range(n):
        for i in range(1, 4095):
            b[i] = u8((int(a[i - 1]) + int(a[i]) * 2 + int(a[i + 1])) // 4)
        a, b = b, a
    return int(a[100]) + int(a[2000])


def dot(n: int) -> int:
    xs = [i32(i * 7 - 5000) for i in range(1024)]
    t = i32(0)
    for _ in range(n):
        for i in range(1024):
            t = t + xs[i] * xs[1023 - i]
    return int(t)


def mix(n: int) -> float:
    xs = [f32(i * 0.25) for i in range(1024)]
    for _ in range(n):
        for i in range(1023):
            xs[i] = f32(xs[i] * 0.75 + xs[i + 1] * 0.25)
    return float(xs[7])


def kinds(n: int) -> int:
    words = ("if while for return name number if else name name " * 100).split()
    t = 0
    for _ in range(n):
        for w in words:
            if w == "if" or w == "while":
                t += 1
            elif w == "return":
                t += 2
            elif w == "name":
                t += 3
    return t


def main() -> None:
    k = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    t = time.perf_counter()
    print(fnv(200000 * k))
    print(f"part fnv: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(xorshift(100000 * k))
    print(f"part xorshift: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(blur(40 * k))
    print(f"part blur: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(dot(150 * k))
    print(f"part dot: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(mix(100 * k))
    print(f"part mix: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(kinds(100 * k))
    print(f"part kinds: {time.perf_counter() - t:.4f} s", file=sys.stderr)


main()
