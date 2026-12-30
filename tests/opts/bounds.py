# SPDX-License-Identifier: MIT
# Loops written a second time for ints within a bound, and those that are not


def column(
    buf: bytearray,
    tex: bytes,
    y: int,
    end: int,
    v: int,
    dv: int,
    w: int,
    x: int,
    sh: int,
) -> None:
    while y < end:
        buf[y * w + x] = (tex[(v >> 16) & 63] * sh) >> 8
        v += dv
        y += 1


def items(xs: list[int], n: int, k: int) -> int:
    i = 0
    t = 0
    while i < n:
        y = xs[i] * k + i
        t += y - (y >> 3)
        i += 1
    return t


def floats(n: int, d: float) -> int:
    i = 0
    t = 0
    while i < n:
        a = int(i * d)
        t += a * 3 - (a & 7) + i * a
        i += 1
    return t


def counted(n: int, k: int) -> int:
    t = 0
    for i in range(n):
        t += i * k - (i ^ k) + (k >> 1)
    return t


def few(n: int) -> int:
    t = 0
    for i in range(n):
        t += i
    return t


def forever(n: int, k: int) -> int:
    while True:
        n = n * k + 1 - (n >> 1) + (k & n)
        if n > 1000:
            return n


def handled(xs: list[int], i: int, k: int) -> int:
    t = 0
    try:
        while True:
            t += xs[i] * k + i * 3 - (i & 7)
            i += 1
    except IndexError:
        return t


def calls(n: int, k: int) -> int:
    t = 0
    i = 0
    while i < n:
        t += few(i) * k + i * 3 - (i & 7)
        i += 1
    return t


def main() -> None:
    b = bytearray(64)
    column(b, bytes(range(64)), 0, 8, 3 << 16, 70000, 8, 1, 300)
    print(b.hex())
    for k in (3, -(2**24) - 1, 2**31, 2**61 + 3, 2**70):
        print(
            items([1, 2, 3, 2**40, k], 5, k),
            counted(6, k),
            forever(3, k),
            handled([1, 2, k], 0, k),
            calls(4, k),
        )
    print(floats(5, 1.5), floats(5, 2.0**60), floats(4, 1e300) % 1000003, few(9))


main()
