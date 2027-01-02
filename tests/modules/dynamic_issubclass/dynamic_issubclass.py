# snakehead: mode=python
# issubclass() of classes known when the program runs.
import collections
import enum
from decimal import Decimal


class A:
    pass


class B(A):
    pass


class I(enum.IntEnum):
    ONE = 1


P = collections.namedtuple("P", "a b")


def f(T, S):
    try:
        print(issubclass(T, S))
    except TypeError as e:
        print(e)


f(B, A)
f(A, B)
f(A, A)
f(A, object)
f(bool, int)
f(int, bool)
f(int, (str, float))
f(int, (str, (float, int)))
f(int, ())
f(type(P(1, 2)), tuple)
f(type(I.ONE), int)
f(type(I.ONE), str)
f(collections.Counter, dict)
f(collections.OrderedDict, dict)
f(type(Decimal(1)), Decimal)
f(ValueError, Exception)
f(KeyError, (ValueError, LookupError))
f(3, int)
f(int, 3)
print([k.__name__ for k in (A, B, int) if issubclass(k, A)], issubclass(type(True), int))
