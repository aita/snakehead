"""The counter host under CPython: the same API as counter.hpp."""
from snakehead import f32

_total = 0


def add(n: int) -> None:
    global _total
    _total += n


def total() -> int:
    return _total


def label(name: str) -> str:
    return name + "!"


def scale(f: f32) -> f32:
    return f32(_total * f)


def share(per: int) -> int:
    if per == 0:
        raise ZeroDivisionError("share of 0")
    return _total // per
