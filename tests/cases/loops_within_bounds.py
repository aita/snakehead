# SPDX-License-Identifier: MIT
"""Loops that are written a second time for ints within a bound (compiler/ocaml/src/opt/bounds.ml),
with ints at the bounds and past them: what is read after the loop, by a handler around it, of
a module variable."""

total = 0


def through(xs: list[int], n: int) -> tuple[int, int]:
    i = 0
    last = -1
    t = 0
    try:
        while i < n:
            last = xs[i] * 3 + 1
            t += last * i - (last & 7)
            i += 1
    except IndexError:
        return i, last
    return t, last


def after(n: int, k: int) -> tuple[int, int, int]:
    i = 0
    y = 0
    t = k
    while i < n:
        y = i * k + 1
        t += y * 5 - (y >> 2) + i * i
        i += 1
    return y, t, i


def steps(n: int, k: int) -> int:
    i = n
    acc = 1
    while i > 0:
        acc = acc * k + i * 7 - (acc >> 3)
        if acc > 2**200:
            break
        i -= 1
    else:
        acc = -acc
    return acc


def glob(n: int, k: int) -> None:
    global total
    i = 0
    while i < n:
        total += i * k + (k >> 1) * 3
        i += 1


def ranged(n: int, k: int) -> int:
    t = 0
    y = 0
    for i in range(n):
        y = i * k + 3
        t += y * 2 - (y & 31) + k * 5
        if t > 2**70:
            break
    return t + y


def drain(xs: list[int], k: int) -> tuple[int, int]:
    """A condition that changes what it reads: asked once a round, whichever copy asks it."""
    t = 1
    y = 0
    while xs.pop() > 0:
        y = t * k + 7
        t += y * 3 - (y >> 2) + k * 5
        t -= (y & 63) * 9
    return t, len(xs)


def made(n: int, d: float) -> tuple[int, int]:
    """An int made in a round, tested there: past the bound the round is done again by the loop as written."""
    i = 0
    t = 0
    a = -1
    while i < n:
        a = int(i * d)
        t += a * 3 - (a & 7) + i * a
        i += 1
    return t, a


def pixels(
    buf: bytearray,
    tex: bytes,
    y: int,
    end: int,
    v: int,
    dv: int,
    w: int,
    x: int,
    sh: int,
) -> int:
    while y < end:
        if y >= 0:
            buf[(y * w + x) % len(buf)] = ((tex[(v >> 16) & 63] * sh) >> 8) & 255
        v += dv
        y += 1
    return v


print(made(5, 1.5), made(5, 2.0**60), made(4, 1e300), made(0, 2.0))
screen = bytearray(64)
print(pixels(screen, bytes(range(64)), -2, 8, 3 << 16, 70000, 8, 1, 300), screen.hex())
print(
    pixels(screen, bytes(range(64)), -2, 8, 2**62 - 9, 2**59, 8, 1, 2**61), screen.hex()
)
for a in (0, 1, 5, 40):
    for b in (0, 3, -9, 2**24, 2**24 + 1, 2**31, -(2**47) - 1, 2**61 + 5, 2**80):
        print(a, b, after(a, b), steps(a, b), ranged(a, b))
        glob(a, b)
        print(total)
print(through([1, 2, 3], 3), through([1, 2, 2**65], 5), through([], 1))
for k in (3, 2**31, 2**45, 2**61):
    print(drain([0, 0, 0, 0] + [5, 4, 3, 2, 1] * 3, k))
