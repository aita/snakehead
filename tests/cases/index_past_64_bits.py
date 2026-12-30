# SPDX-License-Identifier: MIT
"""Indexes, bounds and counts past 64 bits: CPython's errors, or its values."""


def go(k: int) -> None:
    tup = (1, 2, 3)
    xs = [1, 2, 3]
    s = "abc"
    b = b"abc"
    ba = bytearray(b"abc")
    tv: tuple[int, ...] = (1, 2, 3)
    try:
        print(tup[k])
    except IndexError as e:
        print("tup", e)
    try:
        print(tv[k])
    except IndexError as e:
        print("tv", e)
    try:
        print(xs[k])
    except IndexError as e:
        print("xs", e)
    try:
        print(s[k])
    except IndexError as e:
        print("s", e)
    try:
        print(b[k])
    except IndexError as e:
        print("b", e)
    try:
        print(ba[k])
    except IndexError as e:
        print("ba", e)
    try:
        xs[k] = 1
    except IndexError as e:
        print("set", e)
    try:
        del xs[k]
    except IndexError as e:
        print("del", e)
    try:
        ba[k] = 1
    except IndexError as e:
        print("baset", e)
    try:
        xs.pop(k)
    except (IndexError, OverflowError) as e:
        print("pop", type(e).__name__, e)
    try:
        xs.insert(k, 4)
        print(xs)
    except (IndexError, OverflowError) as e:
        print("insert", type(e).__name__, e)
    try:
        print(
            xs[:k],
            xs[k:],
            xs[::k],
            tv[:k],
            tv[k:],
            s[:k],
            s[k:],
            s[::k],
            b[:k],
            b[k:],
            b[::k],
            tv[::k],
        )
    except (IndexError, OverflowError, ValueError) as e:
        print("slice", type(e).__name__, e)
    try:
        print(s * k)
    except (MemoryError, OverflowError) as e:
        print("mul", type(e).__name__, e)
    try:
        print(xs * k)
    except (MemoryError, OverflowError) as e:
        print("lmul", type(e).__name__, e)
    try:
        print(
            s.find("a", k), s.find("a", -k, k), s.index("c", 0, k)
        )
    except (ValueError, OverflowError) as e:
        print("find", type(e).__name__, e)
    try:
        print(len(s.center(k)))
    except (MemoryError, OverflowError) as e:
        print("center", type(e).__name__, e)
    try:
        xs[k] += 1
    except IndexError as e:
        print("aug", e)


go(2**70)
go(-(2**70))
go(2**63)
go(-(2**63) - 1)
