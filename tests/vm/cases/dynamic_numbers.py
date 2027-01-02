# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What fractions asked for: NotImplemented and the reflected methods, the dunder methods behind
# int(), float(), round(), divmod(), pow(), format() and math's floor, ceil and trunc, and the
# methods of numbers.
import math


class F:
    def __init__(self, n):
        self.n = n

    def __add__(self, o):
        if isinstance(o, (int, F)):
            return F(self.n + (o if isinstance(o, int) else o.n))
        return NotImplemented

    def __radd__(self, o):
        return self + o

    def __floordiv__(self, o):
        return F(self.n // o)

    def __mod__(self, o):
        return F(self.n % o)

    def __divmod__(self, o):
        return F(self.n // o), F(self.n % o)

    def __rdivmod__(self, o):
        return F(o // self.n), F(o % self.n)

    def __pow__(self, o, m=None):
        return F(self.n**o)

    def __rpow__(self, o, m=None):
        return F(o**self.n)

    def __neg__(self):
        return F(-self.n)

    def __pos__(self):
        return F(+self.n)

    def __abs__(self):
        return F(abs(self.n))

    def __int__(self):
        return int(self.n)

    def __float__(self):
        return self.n + 0.5

    def __trunc__(self):
        return 7

    def __floor__(self):
        return 8

    def __ceil__(self):
        return 9

    def __round__(self, k=None):
        return 10 if k is None else F(k)

    def __bool__(self):
        return bool(self.n)

    def __hash__(self):
        return 5

    def __eq__(self, o):
        return isinstance(o, F) and self.n == o.n

    def __lt__(self, o):
        return self.n < o

    def __repr__(self):
        return "F(%s)" % self.n

    def __str__(self):
        return "<%s>" % self.n

    def __format__(self, spec):
        return "fmt:" + spec

    @property
    def num(self):
        return self.n


def main(f, two):
    print(f + 1, 1 + f, f + f)
    try:
        print(f + "x")
    except TypeError as e:
        print(e)
    print(f // two, f % two, divmod(f, two), divmod(two, f))
    print(f**two, two**f, pow(f, two), pow(f, two, 5))
    print(-f, +f, abs(f))
    print(int(f), float(f), bool(f))
    print(math.trunc(f), math.floor(f), math.ceil(f), round(f), round(f, 1))
    print(f < 4, f == f, f != f, hash(f))
    print(f"{f:>10}", format(f, "x"), format(f), f"{f}", str(f), repr(f), "%s %r" % (f, f))
    print(f.num, type(f).__name__)
    print((0.5).as_integer_ratio(), (two / 3).as_integer_ratio(), two.as_integer_ratio())
    print(two.numerator, two.denominator, two.is_integer(), (two / 1).is_integer())
    print(two.bit_length(), math.gcd(two, 6), pow(3, -1, 7), pow(two, 10, 1000))
    f += 1
    print(f)
    print(math.isqrt(two), math.isnan(two / 1), math.copysign(1.0, -two), math.isinf(1e999))
    print(sum([f, f], F(0)), max([f, F(9)], key=lambda q: q.n))
    try:
        print(f > 2)
    except TypeError as e:
        print(e)
    print(two.__class__, int.__name__, isinstance(True, int))
    print(10**two, 10**-two, 10.0**two)
    w = 7
    print(f"{two:>{w}}|{f:{w}}|{two!r:>{w}}|{'ab':^{w}}|{two/3:.{two}f}")
    names = ["x"]
    for bad in (
        lambda: round("x"),
        lambda: math.trunc(names[0]),
        lambda: int(f.num.__class__),
        lambda: f.num.nothing,
        lambda: float("inf").as_integer_ratio(),
        lambda: pow(two, -1, 4),
    ):
        try:
            print(bad())
        except (TypeError, AttributeError, OverflowError, ValueError) as e:
            print(type(e).__name__, e)
    big = two**100
    print(
        big.bit_length(),
        round(big, -5),
        int(big),
        math.floor(1e30),
        (big + 1).as_integer_ratio(),
        pow(big, 3, 1000),
        (1e300).as_integer_ratio()[1],
    )


main(F(3), 2)


# objects equal to numbers, inside containers too
class One:
    def __eq__(self, o):
        return o == 1

    def __hash__(self):
        return hash(1)


def containers(a):
    print((a,) == (1,), (1,) == (a,), a == 1, 1 == a, [a] == [1], [a] == [1.0], a in [1], 1 in [a])
    print({1: "x"}.get(a), {a: 2}.get(1), a in {1, 2}, {"k": a} == {"k": 1}, [None] == [a], [int, str] == [int, str], [int] == [str])


containers(One())
