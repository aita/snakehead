"""operator: the operators as functions, to pass as values (reduce(operator.add, xs)).

Each is typed for the values snakehead's operators take: + of ints, floats and strs; - * / // % of
ints and floats; comparisons of snakehead.Ordered values; the bitwise operators of ints. Not yet
(COMPILER.md, Not yet): itemgetter, attrgetter and methodcaller (their results' types depend on
the arguments' values), and the functions of other types (concat, contains, getitem, is_, not_,
truth, the in-place forms).
"""

from snakehead import Ordered

__all__ = [
    "lt", "le", "eq", "ne", "ge", "gt", "add", "sub", "mul", "truediv", "floordiv", "mod", "neg",
    "and_", "or_", "xor", "invert", "lshift", "rshift", "index",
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


def and_(a: int, b: int, /) -> int:
    """a & b"""
    return a & b


def or_(a: int, b: int, /) -> int:
    """a | b"""
    return a | b


def xor(a: int, b: int, /) -> int:
    """a ^ b"""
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
