# SPDX-License-Identifier: MIT
# Each operation that raises, under an except clause of another class, in a function, a loop and
# a clean-up: nothing after it runs.
import math

BIG = 10**400


def op(k: int, n: int, z: int, s: str, xs: list[int], f: float) -> str:
    """One operation that raises, under an except clause for another class."""
    r = "?"
    try:
        if k == 0: r = str(n / 3)
        elif k == 1: r = str(n / z)
        elif k == 2: r = str(float(n))
        elif k == 3: r = str(f * n)
        elif k == 4: r = str(xs.pop(n))
        elif k == 5: xs.insert(n, 1)
        elif k == 6: r = s.center(n)
        elif k == 7: r = str(s.split(",", n))
        elif k == 8: r = s.replace("a", "b", n)
        elif k == 9: r = f"{n:c}"
        elif k == 10: r = f"{n:.3f}"
        elif k == 11: r = "%f" % n
        elif k == 12: r = "%c" % n
        elif k == 13: r = str(bytes(n))
        elif k == 14: r = str(math.sqrt(n))
        elif k == 15: r = str(math.floor(f * math.inf))
        elif k == 16: r = str(int(f * math.nan) if z == 0 else 0)
        elif k == 17: r = str(round(f * math.inf))
        elif k == 18: r = str(math.pow(10.0, n if n < 1000 else 999))
        elif k == 19: r = str(10.0 ** 999)
        elif k == 20: r = str(math.exp(1000.0))
        elif k == 21: r = str(math.factorial(-5))
        elif k == 22: r = str(math.isqrt(-1))
        elif k == 23: r = str(math.log(0.0))
        elif k == 24: r = str(math.ldexp(1.0, 5000))
        elif k == 25: r = str([0] * n)
        elif k == 26: r = s * n
        elif k == 27: r = str(1 << (z - 1))
        elif k == 29: r = str(divmod(f, z * 1.0))
        elif k == 30: r = str(f % z)
        elif k == 31: r = str(f // z)
        elif k == 32: r = str(z ** -1)
        elif k == 33: r = str(xs[n])
        elif k == 34: r = str(xs[::z])
        elif k == 35: xs[::2] = [1]
        elif k == 36: r = s[n]
        elif k == 37: r = str(ord(s))
        elif k == 38: r = s.encode("ascii").decode()
        elif k == 39: r = str(int("9" * 5000))
        elif k == 40: r = str(n * 10**5000)
        elif k == 41: r = str(math.gcd(n, z)) + str(math.comb(3, -1))
        elif k == 42: r = str(s.index("Q"))
        elif k == 43: r = str(min([x for x in xs if x > 99]))
        elif k == 44: r = str(math.fsum([math.inf, -math.inf]))
        elif k == 45: r = s.ljust(5, "ab")
        elif k == 46: r = str(sum([f, 1.0], n * 1.0))
        elif k == 47: r = str(round(f * 1e308, -308))
        elif k == 48: r = str(math.fmod(math.inf, 1.0))
        elif k == 49: r = str(math.hypot(f, n))
        elif k == 50: r = str(math.floor(n / 1))
        elif k == 51: r = str(max(f, n * 1.0))
        elif k == 52: r = str(f > n) + str(f == n) + str(n < f)
        elif k == 53: r = str(xs.index(n))
        elif k == 54: xs.remove(n)
        elif k == 55: r = s.partition("")[0]
        elif k == 56: r = str(s.count("", n))
        elif k == 57: r = str(bytearray([n]))
        elif k == 58: r = s.expandtabs(n)
        elif k == 59: r = str(int(s, 99))
    except NotImplementedError:
        r = "wrong"
    print("  after op", k)
    return r


def mid(k: int, n: int) -> str:
    xs = [1, 2, 3, 4]
    r = op(k, n, 0, "aé,b", xs, 1.5)
    print("  after mid", k, xs)
    return r + "."


def direct(k: int, n: int, z: int) -> float:
    """Straight in a loop, with a clean-up."""
    t = 0.0
    for i in range(3):
        try:
            if k == 0: t += n / 3
            elif k == 1: t = t + n * 0.5
            elif k == 2: t -= math.sqrt(n)
            elif k == 3: t += max(0.5, n / 7)
            elif k == 4: t = [n / 3, 1.0][0]
            elif k == 5: t = {1: n / 3}[1]
            elif k == 6: t = (n / 3, 2.0)[1]
            elif k == 7: t = abs(n / 3)
            elif k == 8: t = 1.0 if n / 3 > 5 else 2.0
            elif k == 9: t = float(n / 3 > 5 and z == 0)
            elif k == 10: t = -float(n)
            elif k == 11: t = sum([x / 3 for x in [1, n, 2]], 0.0)
        finally:
            t += 1.0
            print("  cleanup", i)
        print("  next", i)
    return t


def main() -> None:
    for k in range(60):
        try:
            print(k, mid(k, BIG)[:60])
        except (OverflowError, ValueError, ZeroDivisionError, IndexError, TypeError, MemoryError) as e:
            # (10.0 ** 999: the system's own number and text of ERANGE)
            print(k, type(e).__name__, "" if k == 19 else str(e)[:90])
    for k in range(12):
        for n in (4, BIG):
            try:
                print(k, direct(k, n, 0))
            except OverflowError as e:
                print(k, e)


main()
