# SPDX-License-Identifier: MIT
"""pickle's edges with objects of the program's classes: where CPython goes on, Snakehead may refuse, with a message
(edges.txt has Snakehead's lines)."""
from __future__ import annotations

import pickle
from dataclasses import dataclass, field
from enum import Enum
from typing import Any

from snakehead.types import narrow


class Pair:
    def __init__(self, xs: list[int], ys: list[int]) -> None:
        self.xs = xs
        self.ys = ys


class Deep:
    def __init__(self, m: dict[str, Any], xs: list[int], t: tuple[int, list[int]]) -> None:
        self.xs = xs
        self.m = m
        self.t = t


class Loop:
    def __init__(self) -> None:
        self.items: list[Loop] = []
        self.any: Any = None


@dataclass
class Late:
    a: int
    b: str = "default"
    c: int = 7


@dataclass(frozen=True)
class Key:
    name: str
    of: Any


class Holder:
    def __init__(self) -> None:
        self.table: Any = None
        self.word = "w"


class Colour(Enum):
    RED = 1


class Painted:
    def __init__(self) -> None:
        self.c = Colour.RED


class Reduced:
    def __init__(self) -> None:
        self.n = 1

    def __reduce__(self) -> Any:
        return (Reduced, ())


class Stated:
    def __init__(self) -> None:
        self.n = 1

    def __getstate__(self) -> Any:
        return {"n": 2}


class Oops(Exception):
    pass


@dataclass(slots=True)
class Slotted:
    n: int


class Never:
    """No code of the program makes one"""

    def __init__(self) -> None:
        self.text = "x"

    def say(self) -> str:
        return self.text + "!"


def text_of(x: Any) -> str:
    if isinstance(x, Pair):
        x.xs.append(5)
        return f"Pair {x.xs} {x.ys}"
    if isinstance(x, Deep):
        x.xs.append(5)
        return f"Deep {x.xs} {x.t}"
    if isinstance(x, Loop):
        return f"Loop {len(x.items)} {x.items[0] is x if x.items else None}"
    if isinstance(x, Late):
        return f"{x!r} {x.a + 1} {x.b.upper()}"
    if isinstance(x, Never):
        return x.say()
    if isinstance(x, Holder):
        return "Holder " + x.word
    if isinstance(x, Key):
        return "Key " + x.name
    if isinstance(x, list):
        return "[" + ", ".join([text_of(y) for y in x]) + "]"
    if isinstance(x, int):
        return str(x)
    return "other"


def load(what: str, data: bytes) -> None:
    try:
        print(what, "gives", text_of(pickle.loads(data)))
    except Exception as e:
        print(what, "raises", type(e).__name__, e)


def dump(what: str, x: Any) -> None:
    try:
        print(what, "gives", pickle.dumps(x))
    except Exception as e:
        print(what, "raises", type(e).__name__, e)


def obj(cls: bytes, state: bytes) -> bytes:
    return b"c__main__\n" + cls + b"\n)\x81" + state


def word(s: bytes) -> bytes:
    return b"\x8c" + bytes([len(s)]) + s


def main() -> None:
    xs = [1, 2]
    load("two fields, one list", pickle.dumps(Pair(xs, xs)))
    load("two fields, equal lists", pickle.dumps(Pair([1], [1])))
    load("a list inside a tuple and a field", pickle.dumps(Deep({}, xs, (1, xs))))
    p = Pair(xs, [3])
    load("an object, twice", pickle.dumps([p, p]))
    own = Loop()
    own.items.append(own)
    load("a loop through a list", pickle.dumps(own))
    own = Loop()
    own.any = own
    load("a loop through an Any", pickle.dumps(own))
    a = word(b"a") + b"K\x01"
    load("all attributes", obj(b"Late", b"}(" + a + word(b"b") + word(b"B") + word(b"c") + b"K\x02ub."))
    load("later ones have defaults", obj(b"Late", b"}(" + a + b"ub."))
    load("one without a default", obj(b"Late", b"}(" + word(b"b") + word(b"B") + b"ub."))
    load("no state", obj(b"Late", b"."))
    load("one that the class has not", obj(b"Late", b"}(" + a + word(b"zz") + b"K\x01ub."))
    load("a method's name", obj(b"Never", b"}(" + word(b"text") + word(b"t") + word(b"say") + b"K\x01ub."))
    load("another type", obj(b"Late", b"}(" + word(b"a") + word(b"no int") + b"ub."))
    load("None", obj(b"Late", b"}(" + word(b"a") + b"Nub."))
    load("a list for a state", obj(b"Late", b"]b."))
    load("a class that nothing else names", obj(b"Never", b"}" + word(b"text") + word(b"seen") + b"sb."))
    load("arguments", b"c__main__\nLate\nK\x01\x85\x81.")
    load("a call", b"c__main__\nLate\nK\x01\x85R.")
    load("no such class", b"c__main__\nLater\n.")
    load("no such module", b"cnowhere\nLater\n.")
    # Holder's state has a dict whose key refers to the Holder itself
    key = obj(b"Key", b"}(" + word(b"name") + word(b"k") + word(b"of") + b"h\x00ub")
    load("a key that refers to its unfinished owner", b"c__main__\nHolder\n)\x81q\x00}(" + word(b"table") + b"}" + key + b"K\x01s" + word(b"word") + word(b"W") + b"ub.")
    load("an unfinished key", b"}" + obj(b"Key", b"") + b"K\x01s.")
    load("an unfinished object in a list", b"]" + obj(b"Never", b"") + b"a.")
    dump("an Enum's member in a field", Painted())
    dump("__reduce__", Reduced())
    dump("__getstate__", Stated())
    dump("an exception", Oops("x"))
    dump("slots", Slotted(1))
    load("__reduce__", b"c__main__\nReduced\n)R.")


main()
