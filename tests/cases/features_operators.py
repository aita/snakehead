"""Operators and expressions, grouped: int and float arithmetic; comparisons and chained
comparisons; and/or/not and conditional expressions; augmented assignment; slices, slice
assignment and del; the numeric builtins (divmod, pow, round, abs, hex/bin/oct/format, hash,
min/max/sorted, percent and str.format); and fixed-width ints, which wrap (u8, u64, i8)."""
from snakehead.types import i8, u8, u64


def noisy(x: int) -> int:
    print("noisy", x)
    return x


def arithmetic() -> None:
    a, b = 17, 5
    print(a + b, a - b, a * b, a / b, a // b, a % b, a ** 2, -a, abs(-a))
    print(7 // -2, 7 % -2, -7 // 2, -7 % 2, 7.5 // 2.0, 7.5 % 2.0, 7.5 % -2.0, 2 ** -2, 2.0 ** 0.5)
    x = 10
    x += 5
    x -= 3
    x *= 2
    x //= 4
    x %= 5
    x **= 3
    f = 10.0
    f %= 3.0
    f //= 0.25
    f **= 2.0
    print(x, f)


def comparisons() -> None:
    x, y = 3, 4
    print(x == 3, x != y, x < y, x <= 3, y > x, y >= 5)
    print((1 < 2) and (3 < 4), (1 > 2) or (3 < 4), not (1 > 2))
    print(1 < noisy(2) < 3, 1 < 5 < 3, 4 > 3 > 2 > 1)
    print("yes" if 3 else "no", 0 if 0 else 1, None is None)


def slices() -> None:
    xs = [0, 1, 2, 3, 4, 5, 6]
    print(xs[1:4], xs[::2], xs[::-1], xs[-2:], xs[10:])
    xs[1:3] = [9, 8, 7]
    print(xs)
    xs[::2] = [100, 200, 300, 400]
    print(xs)
    del xs[1:3]
    print(xs)
    del xs[::2]
    print(xs)
    s = "abcdef"
    print(s[1:4], s[::-1], s[::2])


def builtins() -> None:
    a, b = 17, 5
    print(divmod(a, b), divmod(a, -b), pow(2, 10), pow(3, 4, 5), pow(2, -1, 5))
    print(round(2.5), round(3.5), round(2.675, 2), round(-2.5), round(1234, -2), abs(-2.5))
    print(hex(255), bin(10), oct(8), format(42, ">6"), format(255, "x"), format(1234.5, ".2f"))
    print(hash(42), hash(2.0), hash(True), hash((1, 2)))
    print(min(3, 1, 2), max([4, 9, 2]), sorted([3, 1, 2], reverse=True))
    print(sorted(["bbb", "a", "cc"], key=len), min(["bbb", "a", "cc"], key=len), max(["bbb", "a"], key=len))
    print("%(name)s" % {"name": "x"}, "%s %d" % ("a", 2), "%5.2f" % 3.14159)
    print("{0[1]}-{0[0]}-{p[x]}".format([10, 20], p={"x": 99}))
    print([n for n in range(5)], [n for n in range(2, 10, 3)], [n for n in range(5, 0, -2)], sum(n for n in range(4)))


def fixed_width() -> None:
    a = u8(250)
    a += 10
    print(a, u8(3) - 5, u8(255) << 4, ~u8(0))
    print(u64(0) - 1, u64(1) << 63, i8(127) + 1, i8(-128) // -1)
    print(u8(200) * 2, u8(255) >> 4, i8(-7) % 2, u8(250) + 20)


def main() -> None:
    arithmetic()
    comparisons()
    slices()
    builtins()
    fixed_width()


main()
