# SPDX-License-Identifier: MIT
# An int past 64 bits where a position, a bound, a count or a byte is wanted: what CPython raises,
# or the bound clamped.
import sys


def big(sign: int) -> int:
    return sign * (2**64 + 3) * len(sys.argv)


def bounds(n: int) -> None:
    s, t = "abcab", "é漢字é漢"
    xs = [1, 2, 3, 1]
    b, ba = b"abcab", bytearray(b"abcab")
    print(s[n:], s[:n], s[1:n], s[n:3], t[n:], t[:n], t[1:n], t[n:3], s[n:n], t[::n], s[n::-1], s[:n:-1])
    print(xs[n:], xs[:n], xs[1:n], xs[n:3], xs[::n], xs[n::-1])
    print(b[n:], b[:n], b[1:n], b[::n], ba[n:], ba[:n], ba[1:n], ba[::n])
    print(s.find("a", n), s.find("b", 0, n), s.rfind("a", n), s.rfind("a", 0, n), s.count("a", n), s.count("a", 0, n))
    print(t.find("é", n), t.find("漢", 0, n), t.rfind("é", n), t.rfind("é", 0, n), t.count("é", n), t.count("é", 0, n))
    print(s.startswith("a", n), s.startswith("a", 0, n), s.endswith("b", n), s.endswith("b", 0, n))
    print(b.find(b"a", n), b.find(b"b", 0, n), b.count(b"a", n), b.startswith(b"a", n), b.endswith(b"b", 0, n), ba.find(b"a", n))
    ys = xs[:]
    ys[n:] = [7]
    print(ys)
    ys[:n] = [8, 9]
    print(ys)
    del ys[1:n]
    print(ys)
    ba[n:] = b"xy"
    print(ba)
    del ba[:n]
    print(ba)


def attempt(k: int, n: int) -> None:
    s, t = "abcab", "é漢字é漢"
    xs = [1, 2, 3, 1]
    b, ba = b"abcab", bytearray(b"abcab")
    if k == 0:
        print(s[n])
    elif k == 1:
        print(t[n])
    elif k == 2:
        print(xs[n])
    elif k == 3:
        xs[n] = 4
    elif k == 4:
        del xs[n]
    elif k == 5:
        print(xs.pop(n))
    elif k == 6:
        xs.insert(n, 5)
    elif k == 7:
        print(b[n])
    elif k == 8:
        print(ba[n])
    elif k == 9:
        ba[n] = 4
    elif k == 10:
        ba[0] = n
    elif k == 11:
        del ba[n]
    elif k == 12:
        print(ba.pop(n))
    elif k == 13:
        ba.insert(n, 5)
    elif k == 14:
        ba.append(n)
    elif k == 15:
        print(bytes([1, n]))
    elif k == 16:
        print(bytearray([1, n]))
    elif k == 17:
        print(bytes(n))
    elif k == 18:
        print(bytearray(n))
    elif k == 19:
        print(chr(n))
    elif k == 20:
        print(s * n)
    elif k == 21:
        print(xs * n)
    elif k == 22:
        print(b * n)
    elif k == 23:
        print(ba * n)
    elif k == 24:
        print(s.split("b", n))
    elif k == 25:
        print(s.rsplit(None, n))
    elif k == 26:
        print(s.replace("a", "x", n))
    elif k == 27:
        print(s.center(n))
    elif k == 28:
        print(s.ljust(n))
    elif k == 29:
        print(s.zfill(n))
    elif k == 30:
        print(s.expandtabs(n))
    elif k == 31:
        print(b.split(b"b", n))
    elif k == 32:
        print(b.replace(b"a", b"x", n))
    elif k == 33:
        print(b.split(None, n))
    elif k == 34:
        print(n in b)
    elif k == 35:
        ba.extend([n])
    elif k == 36:
        print(round(1.5, n))
    elif k == 37:
        xs[::n] = [3]
        print(xs)
    elif k == 38:
        del xs[::n]
        print(xs)
    elif k == 39:
        xs[n] += 1
    elif k == 40:
        ba.remove(n)
    elif k == 41:
        print("" * n, [0][:0] * n, b"" * n)
    elif k == 42:
        xs *= n
        print(xs)
    elif k == 43:
        print(b.find(n), b.count(n))
    elif k == 44:
        print(f"{n:c}")
    elif k == 45:
        print("%c" % n)
    elif k == 46:
        ba *= n
        print(ba)
    elif k == 47:
        print(f"{1.5:.{n}f}")
    elif k == 48:
        print(f"{1.5:{n}}")


def main() -> None:
    for sign in (1, -1):
        bounds(big(sign))
        for k in range(49):
            try:
                attempt(k, big(sign))
            except (ValueError, IndexError, OverflowError, MemoryError) as e:
                print(k, sign, type(e).__name__, e)


main()


def rounds() -> None:
    n = 7 * 10**100001
    print(round(n, -100001) == n, round(n, -100002) == 10**100002, round(n, -100003), round(5, -1), round(15, -1), round(-6, -1), round(0, -5), round(51, -2), round(50, -2))


rounds()


def empty_pops() -> None:
    xs: list[int] = []
    ba = bytearray()
    for k in range(4):
        try:
            if k == 0:
                xs.pop()
            elif k == 1:
                xs.pop(3)
            elif k == 2:
                ba.pop()
            else:
                ba.pop(0)
        except IndexError as e:
            print(k, e)


empty_pops()
