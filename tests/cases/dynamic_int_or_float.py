# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Names that hold an int or a float and nothing else (docs/design/flow-types.md, 13): an int stays an int, and every
# operation gives what CPython's does, at the edges of both too.


class Vec:
    def __init__(self, x, y=0):
        self.x = x
        self.y = y

    def __add__(self, o):
        return Vec(self.x + o.x, self.y + o.y)

    def __sub__(self, o):
        return Vec(self.x - o.x, self.y - o.y)

    def scale(self, k):
        return Vec(self.x * k, k * self.y)

    def dot(self, o):
        return self.x * o.x + self.y * o.y

    def __repr__(self):
        return f"Vec({self.x}, {self.y!r})"


def tried(f, a, b):
    try:
        return f(a, b)
    except OverflowError as e:
        # (of a float's power: the text after the number is the C library's)
        text = "" if isinstance(e.args[0], int) else ": " + str(e)
        return type(e).__name__ + text
    except (ZeroDivisionError, TypeError) as e:
        return type(e).__name__ + ": " + str(e)


def add(a, b):
    return a + b


def sub(a, b):
    return a - b


def mul(a, b):
    return a * b


def div(a, b):
    return a / b


def floordiv(a, b):
    return a // b


def mod(a, b):
    return a % b


def compared(a, b):
    return (a < b, a <= b, a == b, a != b, a > b, a >= b)


def with_constants(a, b):
    return (1 - a, a - 1, 2 * a, a * 2.0, a + 0.5, 3 / (b * b + 1), a < 1, 1 < a, a == 0, 0.5 <= a, 1 < a < 3)


def alone(a, b):
    return (-a, +a, abs(a), bool(a), not a, a ** 2, a ** 0, int(a) if a == a and abs(a) < 1e300 else None, "%.3g" % b, str(a), repr(b), f"{a}", hash(a) == hash(b))


VALUES = [0, 1, -3, 7, 2**62, -(2**62), 2**53 + 1, 2**80, -(2**70), 0.0, -0.0, 0.5, -2.5, 7.0, 9007199254740992.0, 1e300, float("inf"), float("nan")]


def total(n, step):
    t = 0
    for i in range(n):
        t += i * step
    return t


def grows(k):
    a, out = 1, []
    for i in range(k):
        a = a * 1000003 if i % 40 else a * 1.5
        a = 3 if a > 1e30 else a
        out.append(a)
    return out[-3:]


def big_kept(n):
    # (big ints are on the heap: what is held over a call that allocates stays)
    held = 2**200 if n % 2 == 0 else 0.5
    junk = [str(i) * 3 for i in range(2000)]
    more = held + (2**201 if n % 2 == 0 else 1.5)
    junk = [str(i) + "x" for i in range(2000)]
    return more - held, len(junk)


def least(xs):
    best = xs[0]
    for x in xs:
        if x < best:
            best = x
    return best, min(xs), max(xs), sum(xs), sorted(xs)


def main():
    a, b = Vec(1, 2), Vec(0.5)
    print(a + b, a - b, a.scale(2), a.scale(0.5), b.scale(3), a.dot(b), a.dot(a), b.dot(b))
    a.x += 1
    b.x += 1
    a.y -= 0.5
    b.y *= 2
    print(a, b)
    for x in VALUES:
        for y in VALUES:
            print(x, y, [tried(f, x, y) for f in (add, sub, mul, div, floordiv, mod)], compared(x, y))
        print(tried(with_constants, x, 3), tried(alone, x, x))
    print(total(5, 2), total(5, 0.5), total(0, 1.5), total(3, 2**70))
    print(grows(100))
    print([big_kept(n) for n in range(4)])
    print(least([3, 1.5, 2]), least([1, 2, 3]), least([2.5]))


main()
