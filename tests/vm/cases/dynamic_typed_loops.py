# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Loops that are written twice, with typed locals and without (docs/design/dynamic-speed.md, 5): each way out of one, names that it
# binds first, values that do not fit the types it asks for, and what changes while it runs
from enum import IntEnum


def ends(data, n, k, how):
    """while: the end, break, else, return"""
    i = 0
    total = 0
    last = "none"
    while i < n:
        b = data[i] * k + 1
        total += b & 255
        i += 1
        if how == "break" and total > 300:
            last = "broke"
            break
        if how == "return" and i * 2 > n:
            return ("returned", i, total, b)
        if how == "continue" and i % 2 == 0:
            continue
        total = total * 3 % 1009
    else:
        last = ("else", i, total)
    return i, total, last


def first_bound(data, n, k):
    """b and i are bound in the loop alone"""
    for i in range(n):
        if data[i] * k > 100:
            b = data[i] * k + i
            c = b * 2 - i
    try:
        return i, b, c
    except UnboundLocalError as e:
        return str(e)


def rebound(data, n):
    """x is an int, then a str"""
    x = 1
    for i in range(n):
        x = x * 3 + data[i] - i
        if x > 1000:
            x = "large"
            return x
    return x


def nested(data, w, h):
    """the names go round an outer loop"""
    at = 0
    seen = []
    s = 0
    for y in range(h):
        x = 0
        while x < w:
            s = s * 7 + data[at] - x * y
            s %= 100003
            at += 1
            x += 1
        seen.append((x, at, s))
    return seen, at


def floats(a, b, n):
    s = 0.0
    for i in range(n):
        d = a * i - b
        s += d * d / (1.0 + d * d)
        if s > 1e6 or d < -1e6:
            s = s * 0.5
    return s


def stored(out, data, n, k):
    j = 0
    while j < n:
        out[j] = (data[j] * k + j) >> 3
        out[j + 1] = data[j] ^ 255
        j += 2
    return bytes(out)


def shrinking(out, n, shrink):
    """what it calls makes the bytearray shorter"""
    i = 0
    s = 0
    while i < n:
        s = s * 3 + out[i] + i * 2
        s &= 65535
        shrink(out, i)
        i += 1
    return i, s


def stored_shrinking(out, n, shrink):
    """the same, where the loop stores"""
    s = 0
    for i in range(n):
        out[i] = (i * 7 + s) & 127
        shrink(out, i)
        s = s * 3 + out[i - 1] + out[-1] - i
        s &= 4095
    return s


def shared(data, n):
    """i is a closure's too"""
    fs = []
    t = 0
    for i in range(n):
        t += data[i] * 2 + i * 3 - 1
        t ^= i
    fs.append(lambda: (i, t))
    try:
        return fs[0]()
    except NameError as e:
        return str(e).split(".")[0]


def in_try(data, n):
    i = 0
    t = 0
    try:
        while i < n:
            t += data[i] * 2 + i * 3 - 1
            i += 1
    except IndexError as e:
        return i, t, str(e)
    return i, t


def negative(data, n):
    t = 0
    for i in range(n):
        t = t * 5 + data[-i - 1] - data[i - 1] * 2 + data[-i - 1]
        t %= 10007
    return t


def large(n, m):
    x = 1
    y = 3
    for i in range(n):
        x = x * m + i
        y = (y * x + 1) % (m * m + 7)
        y += x >> 3
    return x, y


def swapped(n):
    a = 0
    b = 1
    for i in range(n):
        a, b = b, a + b
        a = a % 1000003 + i * 0
        b = b % 1000003 + i - i
    return a, b


class Data:
    """No bytes, but its items are ints"""

    def __init__(self, xs):
        self.xs = xs

    def __getitem__(self, i):
        return self.xs[i]


class Small(IntEnum):
    TWO = 2
    THREE = 3


def tried(f, *args):
    try:
        return f(*args)
    except (TypeError, IndexError, ValueError, ZeroDivisionError, OverflowError) as e:
        return type(e).__name__ + ": " + str(e)


def pop_at_five(out, i):
    if i == 5:
        del out[6:]


def grow(out, i):
    if i < 4:
        out.append(i)


def main():
    kinds = [
        b"\x01\x50\xff\x00\x10\x33",
        bytearray(b"\x07\x60\x02\x09\xfe\x31"),
        [1, 200, 3, 4, 5, 60],
        (9, 8, 7, 6, 5, 4),
        Data([3, 1, 4, 1, 5, 9]),
        [1.5, 2, 3, 4, 5, 6],
        [True, 2, 3, 4, 5, 6],
        "string",
        None,
    ]
    for data in kinds:
        for n in [0, 1, 6, 7, True, 2.0, None, Small.TWO]:
            for k in [3, 2.5, True, 2**70, "s", Small.THREE]:
                for how in ["end", "break", "return", "continue"]:
                    print(tried(ends, data, n, k, how), end=" ")
                print(tried(first_bound, data, n, k), end=" ")
            print(
                tried(rebound, data, n),
                tried(shared, data, n),
                tried(in_try, data, n),
                tried(negative, data, n),
            )
        print(
            tried(nested, data, 2, 3),
            tried(nested, data, 3, 3),
            tried(nested, data, 0, 2),
            tried(nested, data, 2.0, 1),
        )
    for a in [2.0, 2, 1e300, -0.0, True, "s", float("inf")]:
        for b in [1.5, 1, 1e308, None]:
            print(
                tried(floats, a, b, 5),
                tried(floats, a, b, 0),
                tried(floats, b, a, 3),
                end=" ",
            )
        print()
    for out in [bytearray(8), bytearray(5), [0] * 8, b"12345678", None]:
        for k in [1, 8, 9, -1, 1.0]:
            print(
                tried(stored, out, b"\x05\x06\x07\x08\x09\x0a", 6, k),
                out if out is None else list(out),
                end=" ",
            )
        print()
    for f in [pop_at_five, grow]:
        print(
            tried(shrinking, bytearray(b"12345678"), 8, f),
            tried(shrinking, bytearray(b"12345678"), 5, f),
            tried(shrinking, bytearray(b"1234"), 6, f),
            tried(shrinking, [1, 2, 3, 4, 5, 6, 7, 8], 8, f),
            tried(stored_shrinking, bytearray(8), 8, f),
            tried(stored_shrinking, bytearray(3), 5, f),
        )
    for n in [0, 5, 80]:
        for m in [2, 10, 2**62, -3, 1.5, 0, Small.TWO, True]:
            print(tried(large, n, m), end=" ")
        print(swapped(n))


main()
