# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What snakehead.types.make reads a value with whose type is known only when the program runs (compiler/ocaml/src/semantic/check.ml,
snakehead_make): the items it makes a container of, and the numbers it converts."""

from typing import Any


def _wrong(wanted, x):
    return TypeError(f"expected {wanted}, got {type(x).__name__}")


def items(x: Any) -> list[Any]:
    """The items of any iterable."""
    return list(x)


def pairs(x: Any) -> list[Any]:
    """The keys and the values of a dict, or of pairs as dict() takes them, one after the other."""
    out = []
    for k, v in dict(x).items():
        out.append(k)
        out.append(v)
    return out


def fields(x: Any, n: int, wanted: str) -> list[Any]:
    """The n items of a tuple."""
    if not isinstance(x, (tuple, list)):
        raise _wrong(wanted, x)
    if len(x) != n:
        raise TypeError(f"expected {wanted}, got {len(x)} items")
    return list(x)


def whole(x: Any) -> int:
    if isinstance(x, int):
        return int(x)
    raise _wrong("int", x)


def real(x: Any) -> float:
    if isinstance(x, (int, float)):
        return float(x)
    raise _wrong("float", x)


def number(x: Any, bools: bool, ints: bool, floats: bool) -> Any:
    """x for a union: a number as the first of bool, int and float that the union has and that holds it."""
    if isinstance(x, bool) and not bools or isinstance(x, int) and not isinstance(x, bool) and not ints:
        return int(x) if ints else float(x) if floats else x
    return x


def loose(x: Any) -> Any:
    """A container as dynamic code makes its own, of any items, and those in it too."""
    t = type(x)
    if t is list:
        return [loose(y) for y in x]
    if t is dict:
        return {k: loose(v) for k, v in x.items()}
    if t is set:
        return set(x)
    if t is tuple:
        return tuple([loose(y) for y in x])
    return x


def arg(t: Any, at: Any, x: Any) -> Any:
    """(the compiler's own: Check.made_argument)"""
    return x


def fixed_deque(q: Any, left: Any, right: Any) -> Any:
    """The empty deque q of dynamic code with the items of `right`: its two lists take such items only, and so does it."""
    q._snk_left = left
    q._snk_right = right
    if q._snk_limit >= 0:
        del right[: max(len(right) - q._snk_limit, 0)]
    return q
