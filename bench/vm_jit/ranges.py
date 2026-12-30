# SPDX-License-Identifier: MIT
"""Loops over ints whose range the compiler knows, and over lists of plain and of fixed-width items, for the notes of
types and ranges in the bytecode (docs/design/typed-bytecode.md)."""
import sys
import time

from snakehead import f32, i32, u8


def lcg(n: int) -> int:   # (every value's range is known)
    a = 1
    s = 0
    for i in range(n):
        a = (a * 1103515 + 12345) % 2147483648
        s = (s ^ a) & 65535
    return s


def mix(n: int) -> int:   # (sums and differences alone: the most overflow tests for the work done)
    a = 1
    b = 2
    c = 3
    for i in range(n):
        a = (a + b + i) & 0xFFFFF
        b = (b + c - a) & 0xFFFFF
        c = (c - b + a) & 0xFFFFF
    return a + b + c


def histogram(n: int) -> int:   # (a list of plain ints: any item may be a big one)
    xs = [(i * 7919) % 256 for i in range(4096)]
    counts = [0] * 256
    for _ in range(n):
        for x in xs:
            counts[x] += 1
    return counts[7]


def total(n: int) -> int:
    xs = [i % 1000 for i in range(4096)]
    t = 0
    for _ in range(n):
        for i in range(len(xs)):
            t += xs[i]
    return t


def life(n: int) -> int:
    w = 64
    g = [1 if (i * i) % 7 < 3 else 0 for i in range(w * w)]
    h = [0] * (w * w)
    for _ in range(n):
        for y in range(1, w - 1):
            for x in range(1, w - 1):
                p = y * w + x
                s = g[p - w - 1] + g[p - w] + g[p - w + 1] + g[p - 1] + g[p + 1] + g[p + w - 1] + g[p + w] + g[p + w + 1]
                h[p] = 1 if s == 3 or (s == 2 and g[p] == 1) else 0
        g, h = h, g
    return sum(g)


def bytes_blur(n: int) -> int:   # (fixed widths: the instruction does not say which)
    a: list[u8] = [u8((i * 31) % 256) for i in range(4096)]
    b: list[u8] = [u8(0) for _ in range(4096)]
    for _ in range(n):
        for i in range(1, 4095):
            b[i] = u8((int(a[i - 1]) + int(a[i]) * 2 + int(a[i + 1])) // 4)
        a, b = b, a
    return int(a[100]) + int(a[2000])


def total32(n: int) -> int:
    xs: list[i32] = [i32(i % 1000) for i in range(4096)]
    t = 0
    for _ in range(n):
        for i in range(len(xs)):
            t += int(xs[i])
    return t


def saxpy32(n: int) -> float:
    xs: list[f32] = [f32(i * 0.5) for i in range(4096)]
    t = 0.0
    for _ in range(n):
        for i in range(len(xs)):
            t += float(xs[i]) * 0.25
    return t


def main() -> None:
    k = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    t = time.perf_counter()
    print(lcg(400000 * k))
    print(f"part lcg: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(mix(400000 * k))
    print(f"part mix: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(histogram(200 * k))
    print(f"part histogram: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(total(200 * k))
    print(f"part total: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(life(40 * k))
    print(f"part life: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(bytes_blur(60 * k))
    print(f"part bytes_blur: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(total32(100 * k))
    print(f"part total32: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(saxpy32(100 * k))
    print(f"part saxpy32: {time.perf_counter() - t:.4f} s", file=sys.stderr)


main()
