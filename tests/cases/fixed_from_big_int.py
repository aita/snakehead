# SPDX-License-Identifier: MIT
# u64(n), i32(n) and the others of an int past 64 bits: its low bits; and what they compute.
from snakehead.types import i8, i16, i32, i64, u8, u16, u32, u64


def f(k: int, v: int) -> str:
    c = u64(v & (2**64 - 1))
    d = u64(7)
    if k == 0: return str(int(c) + 1)
    if k == 1: return f"{c + d}"
    if k == 2: return f"{c >> 3}"
    if k == 3: return f"{c // d} {c % d}"
    if k == 4: return f"{c > d}"
    if k == 5: return str(c)
    if k == 6: return f"{c}"
    if k == 7: return f"{int(c)}"
    if k == 8: return f"{c * d} {c - d}"
    if k == 9: return str(float(c))
    if k == 10: return str([c])
    if k == 11: return str({c: c})
    if k == 12: return str(c == v & (2**64 - 1))
    if k == 13:
        w = u64(v & 0xFFFFFFFFFFFFFFFF)
        return str(w)
    if k == 14: return f"{c:x} {c:,}"
    if k == 15: return "%d" % c
    if k == 16: return str(u8(v & 255)) + str(i64(v % 2**63))
    if k == 17: return str(u64(v % 2**64))
    if k == 18: return str(c < 2**63) + str(v == c)
    return str(max(int(c), 3))


def main() -> None:
    for k in range(20):
        for v in (5, 2**63 + 9, -3, 2**70 - 1):
            try:
                print(k, v, f(k, v))
            except OverflowError as e:
                print(k, v, e)


main()


def widths() -> None:

    for v in (2**64 + 2**31 + 200, -(2**70) - 5, 2**63, -(2**63) - 1, 255, -129, 2**62):
        print(i8(v), i16(v), i32(v), i64(v), u8(v), u16(v), u32(v), u64(v), i64(v) + i64(1))


def shifts(n: int) -> None:
    for k in range(6):
        try:
            if k == 0: print(i32(3) << n)
            if k == 1: print(i64(-3) >> n)
            if k == 2: print(u64(3) >> n)
            if k == 3: print(u8(3) << n)
            if k == 4: print(i64(3) + i64(n), i32(n) * i32(n))
            if k == 5: print([u8(x) for x in (n, n + 1, -n)], u64(n) == n, i64(n) < 5)
        except (ValueError, OverflowError) as e:
            print(k, type(e).__name__, e)
    try:
        x = i32(5)
        x <<= n
        print(x)
        y = u64(2**64 - 1)
        y >>= n
        print(y)
    except ValueError as e:
        print("aug", e)


widths()
for count in (1, 40, 64, 2**64 + 1, -1, -(2**70)):
    shifts(count)
