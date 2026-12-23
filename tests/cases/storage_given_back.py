# SPDX-License-Identifier: MIT
# Strs grown in place and big ints given back at once, where another name may hold the same
# value.
def strs(z: str, one: int, zero: int) -> None:
    s = "abc漢"
    s += z + "d"
    a = s * one
    s += "1"
    b = s + z
    s += "2"
    c = z + s
    s += "3"
    d = s[zero:]
    s += "4"
    e = s[:]
    s += "5"
    f = s[::one]
    s += "6"
    g = s if one else z
    s += "7"
    h = s if s else z
    s += "8"
    xs = [s]
    s += "9"
    i = s.replace("Q", "R")
    s += "a"
    j = s.strip()
    s += "b"
    k = f"{s}"
    s += "c"
    l = "%s" % s
    s += "d"
    m = str(s)
    s += "e"
    n = s.join(["only"])
    p = "".join([s])
    s += "f"
    q = s.ljust(zero)
    s += "g"
    t = max(s, z)
    s += "h"
    u = {s: s}
    s += "i"
    v = s.removeprefix("zzz")
    s += "j"
    w = s.zfill(one)
    s += "k"
    x = s.expandtabs()
    s += "l"
    y = s.split("Q")[0]
    s += "m"
    aa = s.partition("Q")[0]
    s += "n"
    bb = (s, 1)
    s += "o"
    cc = s.translate({1: 2})
    s += "p"
    dd = s.casefold()
    ee = s
    s += s
    s = s + s + z
    print(a, b, c, d, e, f, g, h, xs, i, j, k, l, m, n, p, q, t, u, v, w, x, y, aa, bb, cc, dd, ee, s, sep="\n")


def one_char(z: str) -> None:
    s = z + "漢"
    a = s[0]
    b = s[-1:]
    s += "x"
    c = s[:1]
    s = c
    s += "é"
    d = s[1]
    s += "y"
    print(a, b, c, d, s)


def loops(xs: list[str], z: str) -> list[str]:
    out: list[str] = []
    s = ""
    for x in xs:
        s += x
        if len(s) == 3:
            out.append(s)
            continue
        if len(s) == 5:
            t = s
            s += "!"
            out.append(t)
        s = s + x + z
        for ch in s:
            s += ch
            if len(s) > 12:
                break
    out.append(s)
    s2 = s
    while len(s2) < 40:
        s2 += s2
        if len(s2) > 30:
            out.append(s2)
            break
    else:
        out.append("else")
    return out + [s, s2]


def raising(xs: list[str], z: str) -> str:
    s = "ab" + z
    keep = s
    for x in xs:
        try:
            s += x + str(int(x))
        except ValueError:
            s += "?"
            keep = s
        finally:
            s += "."
    return keep + "|" + s


def ints(a: int, n1: int, n0: int) -> None:
    held = a
    x = a + n0
    x += n0
    y = x * n1
    y -= n0
    z = a**n1
    z += n1
    w = a // n1
    w += n1
    v = a << n0
    v += n1
    u = a >> n0
    u ^= n1
    t = a | n0
    t += n1
    s = a & a
    s += n1
    r = a % (a + n1)
    r += n1
    q = -a
    q = -q
    q += n1
    p = a ^ n0
    p *= p
    print(held == a, x, y, z, w, v, u, t, s, r, q, p, a)


def int_errors(a: int, zero: int) -> None:
    x = a + 1
    try:
        x = x * a
        x //= zero
    except ZeroDivisionError:
        print("div", x)
        x += 1
    try:
        x <<= zero - 1
    except ValueError:
        print("shift", x)
    try:
        x = x % zero
    except ZeroDivisionError:
        x = x - 1
    print(x)


def fibs(n: int) -> tuple[int, int]:
    a, b = 0, 1
    p = 0
    for i in range(n):
        a, b = b, a + b
        if i % 50 == 7:
            p = a
        if i == n - 3:
            break
        p = p + b
        b, a = b, a
    return a, p


def moves(n: int) -> int:
    a = 2**70 + n
    b = 0
    t = 0
    while n > 0:
        b = a
        a = b * 3 + n
        n -= 1
        if n % 3 == 0:
            t = b
            continue
        if n % 7 == 0:
            a = t + 2**65
        b = t - a
        if b < 0 - 2**200:
            break
    return a + b + t


def main() -> None:
    strs("", 1, 0)
    one_char("")
    print(loops(["a", "bé", "c", "漢", "de"], ""))
    print(raising(["1", "x", "22", "y", "3"], ""))
    for a in (2**64 + 5, -(2**90), 7, 2**62):
        ints(a, 1, 0)
        int_errors(a, 0)
    print(fibs(300), fibs(5))
    print(moves(5), moves(100))


main()
