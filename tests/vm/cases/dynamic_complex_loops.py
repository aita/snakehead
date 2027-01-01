# snakehead: mode=python
# A loop with a power that may be a complex number runs first as one of floats, and from its start where one is none.
import math
import traceback


def total(xs, p):
    s = 0.0
    for x in xs:
        y = x ** p
        s += y * 2.0 - y / 3.0 + x
    return s


print(total([0.0, 1.0, 2.25, 9.0], 0.5))
print(total([1.0, 2.25, -4.0, 9.0], 0.5))
print(total([-0.0, float("inf")], 0.5))
print(total([1.0, float("nan"), 2.0], 0.5))
try:
    total([4.0, 0.0], -0.5)
except ZeroDivisionError as e:
    print(e, e.__context__, [(f.name, f.lineno) for f in traceback.extract_tb(e.__traceback__)])
try:
    total([4.0, 1e300], 2.5)
except OverflowError as e:
    print(e, e.__context__)


def read_on(it, p):
    s = 0.0
    for x in it:
        s += x ** p
    return s


print(read_on(iter([1.0, 4.0, -9.0, 16.0]), 0.5))
print(read_on((x for x in [1.0, 4.0, -9.0, 16.0]), 0.5))
print(read_on(map(float, [1, 4, -9, 16]), 0.5))


def longer(kept, more, p):
    s = 0.0
    for x in more:
        kept += more[:1]
        s += x ** p
    return s


kept = [0.5]
print(longer(kept, [1.0, -4.0], 0.5), kept)


class Loud:
    def __init__(self, v):
        self.v = v

    def __pow__(self, p):
        print("pow", self.v)
        return self.v ** p

    def __ge__(self, other):
        print("never asked")
        return True


def objects(xs, p):
    s = 0.0
    for x in xs:
        s += x ** p
    return s


print(objects([Loud(1.0), Loud(4.0)], 0.5))


def ints(xs, p):
    s = 0
    for x in xs:
        s += x ** p
    return s


print(ints([1, 2, 3], 2), ints([1, 2, 3], -1), ints([4, 9], 0.5), ints([-4, 9], 0.5), ints([2, 3], 100))


def in_place(x, p, n):
    "Its text."
    i = 0
    while i < n:
        x **= p
        i += 1
        if x > 100.0:
            break
    else:
        return x
    return -x


print(in_place(2.0, 1.5, 3), in_place(2.0, 1.5, 9), in_place(-2.0, 1.5, 2), in_place.__doc__, in_place.__name__)


def ints_real(xs, p):
    s = 0
    for x in xs:
        s += x ** p
    return s


print(ints_real([4, 9], 0.5), ints_real([4, -4], 0.5), ints_real([10**400], 2.0) if False else "")
try:
    ints_real([4, 10**400], 0.5)
except OverflowError as e:
    print(e)


def nested(xs, p):
    s = 0.0
    for i, x in enumerate(xs):
        for y in reversed(xs):
            s += (x - y) ** p * i + math.sqrt(abs(x))
    return s


print(nested([1.0, 1.0], 0.5), nested([1.0, 2.0, 4.0], 0.5))


def index_error(xs, p):
    s = 0.0
    for i in range(3):
        s += xs[i] ** p
    return s


try:
    index_error([1.0, 4.0], 0.5)
except IndexError as e:
    print(e, e.__context__)


def result(xs, p):
    r = 0.0
    for x in xs:
        r = x ** p
    return r


print(result([4.0], 0.5), result([-4.0], 0.5))


def round(x):
    print("own round", x)
    return x


def own(xs, p):
    s = 0.0
    for x in xs:
        s += round(x) ** p
    return s


print(own([4.0, -4.0], 0.5))
