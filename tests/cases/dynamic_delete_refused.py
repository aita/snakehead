"""del o[k] of what has no items to delete, and o.x = v of what takes no attribute: CPython's words."""

# snakehead: mode=python
from typing import NamedTuple


class P(NamedTuple):
    x: int


class C:
    pass


def drop(o, k):
    del o[k]


for v in (None, 5, "a", (1,), P(1), C(), 2.5, True, drop, {1}, range(3)):
    for k in (0, "k", True):
        try:
            drop(v, k)
        except TypeError as e:
            print(e)


def store(o, v):
    o.zz = v


for v in (None, 5, "a", (1,), C(), 2.5, True, {1}, [1], {"a": 1}, b"x"):
    try:
        store(v, 1)
        print(type(v).__name__, v.zz)
    except AttributeError as e:
        print(e)
