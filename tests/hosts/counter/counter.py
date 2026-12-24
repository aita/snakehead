"""The counter host under CPython: the same API as counter.hpp."""
from snakehead.types import f32

_total = 0


def _c_int64(n: int) -> int:
    # a binding's conversion of an int argument to the host's std::int64_t
    if not -(2**63) <= n < 2**63:
        raise OverflowError("int too big to convert")
    return n


def add(n: int) -> None:
    global _total
    _total += _c_int64(n)


def total() -> int:
    return _total


def label(name: str) -> str:
    return name + "!"


def scale(f: f32) -> f32:
    return f32(_total * f)


def share(per: int) -> int:
    per = _c_int64(per)
    if per == 0:
        raise ZeroDivisionError("share of 0")
    return _total // per
