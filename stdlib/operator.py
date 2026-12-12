# SPDX-License-Identifier: MIT
"""operator: the operators as functions, to pass as values (reduce(operator.add, xs)).

Each is typed for the values Snakehead's operators take: + of ints, floats and strs; - * / // % of
ints and floats; comparisons of snakehead.Ordered values; the bitwise operators of ints; contains,
countOf, indexOf, getitem, setitem and delitem of lists. Not yet (COMPILER.md, Not yet):
itemgetter, attrgetter and methodcaller (their results' types depend on the arguments' values),
pow (an int to a negative int is a float), the functions of other types (concat, is_, is_not,
not_, truth, the sequence functions of other sequences) and the in-place forms.
"""

from snakehead import Ordered

__all__ = [
    "lt", "le", "eq", "ne", "ge", "gt", "add", "sub", "mul", "truediv", "floordiv", "mod", "neg",
    "and_", "or_", "xor", "invert", "lshift", "rshift", "index", "pos", "abs", "contains",
    "countOf", "indexOf", "getitem", "setitem", "delitem",
]


def lt[T: Ordered](a: T, b: T, /) -> bool:
    """a < b"""
    return a < b


def le[T: Ordered](a: T, b: T, /) -> bool:
    """a <= b"""
    return a <= b


def eq[T: Ordered](a: T, b: T, /) -> bool:
    """a == b"""
    return a == b


def ne[T: Ordered](a: T, b: T, /) -> bool:
    """a != b"""
    return a != b


def ge[T: Ordered](a: T, b: T, /) -> bool:
    """a >= b"""
    return a >= b


def gt[T: Ordered](a: T, b: T, /) -> bool:
    """a > b"""
    return a > b


def add[T: (int, float, str)](a: T, b: T, /) -> T:
    """a + b"""
    return a + b


def sub[T: (int, float)](a: T, b: T, /) -> T:
    """a - b"""
    return a - b


def mul[T: (int, float)](a: T, b: T, /) -> T:
    """a * b"""
    return a * b


def truediv[T: (int, float)](a: T, b: T, /) -> float:
    """a / b"""
    return a / b


def floordiv[T: (int, float)](a: T, b: T, /) -> T:
    """a // b"""
    return a // b


def mod[T: (int, float)](a: T, b: T, /) -> T:
    """a % b"""
    return a % b


def neg[T: (int, float)](a: T, /) -> T:
    """-a"""
    return -a


def and_[T: (bool, int)](a: T, b: T, /) -> T:
    """a & b: a bool of two bools, as in CPython"""
    return a & b


def or_[T: (bool, int)](a: T, b: T, /) -> T:
    """a | b: a bool of two bools, as in CPython"""
    return a | b


def xor[T: (bool, int)](a: T, b: T, /) -> T:
    """a ^ b: a bool of two bools, as in CPython"""
    return a ^ b


def invert(a: int, /) -> int:
    """~a"""
    return ~a


def lshift(a: int, b: int, /) -> int:
    """a << b"""
    return a << b


def rshift(a: int, b: int, /) -> int:
    """a >> b"""
    return a >> b


def index(a: int, /) -> int:
    """a as an int"""
    return a


def pos[T: (int, float)](a: T, /) -> T:
    """+a"""
    return +a


def abs[T: (int, float)](a: T, /) -> T:
    """abs(a) (the builtin is this function's name here). 0 - a, not -a: abs(0.0) is 0.0, as
    CPython's, where -a would give -0.0."""
    return a if a > 0 else 0 - a


def contains[T: Ordered](a: list[T], b: T, /) -> bool:
    """b in a"""
    return b in a


def countOf[T: Ordered](a: list[T], b: T, /) -> int:
    """The number of items of a equal to b (CPython also counts b itself: a nan, here not)."""
    n = 0
    for x in a:
        if x == b:
            n += 1
    return n


def indexOf[T: Ordered](a: list[T], b: T, /) -> int:
    """The index of the first item of a equal to b (CPython also counts b itself: a nan, here not)."""
    i = 0
    for x in a:
        if x == b:
            return i
        i += 1
    raise ValueError("sequence.index(x): x not in sequence")


def getitem[T](a: list[T], b: int, /) -> T:
    """a[b]"""
    return a[b]


def setitem[T](a: list[T], b: int, c: T, /) -> None:
    """a[b] = c"""
    a[b] = c


def delitem[T](a: list[T], b: int, /) -> None:
    """del a[b]"""
    del a[b]
