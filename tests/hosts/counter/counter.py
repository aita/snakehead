"""The counter host under CPython: the same API as counter.hpp."""
_total = 0


def add(n: int) -> None:
    global _total
    _total += n


def total() -> int:
    return _total


def label(name: str) -> str:
    return name + "!"
