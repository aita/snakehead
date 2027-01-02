# snakehead: mode=python
# SPDX-License-Identifier: MIT
"""Bit operations of values of no known type at the limits of a word, and the items of a bytes and a bytearray, each many times (compiled code)."""


def bits(a, b):
    out = []
    for f in (lambda: a & b, lambda: a | b, lambda: a ^ b, lambda: a << b, lambda: a >> b):
        try:
            out.append(f())
        except (TypeError, ValueError, OverflowError) as e:
            out.append(type(e).__name__)
    return out


def by_constant(a):
    try:
        return [a & 255, a | 1, a ^ -1, a >> 8, a << 8, a >> 47, a << 47, a >> 48, a << 0, 1 << 5 & a]
    except TypeError as e:
        return type(e).__name__


def in_place(a, b):
    try:
        x = a
        x &= b
        y = a
        y |= b
        z = a
        z ^= b
        return x, y, z
    except TypeError as e:
        return type(e).__name__


def items(b, at):
    out = []
    for i in at:
        try:
            out.append(b[i])
        except (IndexError, TypeError) as e:
            out.append(str(e))
    return out


def stores(b, at, values):
    out = []
    for i in at:
        for v in values:
            try:
                b[i] = v
                out.append(b[i])
            except (IndexError, TypeError, ValueError) as e:
                out.append(type(e).__name__)
    return out


def main():
    top = 1 << 47
    numbers = [0, 1, -1, 2, 8, 46, 47, 48, 255, top - 1, -top, top, -top - 1, 1 << 62, -(1 << 70), True, False]
    seen = 0
    for turn in range(4):
        for a in numbers:
            row = [bits(a, b) for b in numbers if b < 100]
            both = [in_place(a, b) for b in numbers]
            if turn == 3:
                print(a, row[:9], by_constant(a), both[-7:])
            seen += len(row) + len(both) + len(by_constant(a))
    print(seen, bits(1.5, 2), bits({1, 2}, {2, 3})[:3], by_constant(2.5), in_place({1}, {2}))
    at = [0, 1, -1, -3, 3, -4, 1 << 60, True, "x", 1.0, None]
    data = bytearray(b"\x00\x7f\xff")
    for turn in range(3):
        shown = items(b"\x00\x7f\xff", at), items(data, at), items("abc", at[:4]), items((1, 2, 3), at[:4]), items([4, 5, 6], at[:4])
        put = stores(data, at, [0, 255, 256, -1, True, 7.0, "y", 128])
        bad = stores(b"abc", [0], [1]), stores([1, 2, 3], [0, -1, 5], ["v", None])
    print(shown)
    print(put, bad, data, len(data))


main()
