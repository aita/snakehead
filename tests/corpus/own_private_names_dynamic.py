# SPDX-License-Identifier: MIT
# snakehead: mode=python
# own_private_names.py in dynamic code, which finds members by their text when it runs
import copy
import gzip
import io
import json
import lzma
import os
import random
from dataclasses import dataclass


class Random(random.Random):
    """A common name for one below random.Random."""

    def __init__(self) -> None:
        super().__init__(1)
        self._index = 3
        self._index_ = 9
        self.__state = "m"

    def _next(self) -> str:
        return "next " + self.__state

    @property
    def _state(self) -> int:
        return self._index * 2

    @staticmethod
    def _start(k: int) -> int:
        return k + 1


class Below(Random):
    def _next(self) -> str:
        self._index += 1
        return "below " + super()._next()


class Annotated(random.Random):
    _index: int
    _state = "of the class"

    def __init__(self) -> None:
        super().__init__(2)
        self._index = 5


@dataclass
class Node:
    """Its class is below none of ours: the same names, in the same program."""

    _index: int
    _next: "Node | None" = None
    _state: str = "s"

    def _start(self) -> int:
        return self._index


@dataclass(frozen=True, order=True)
class Place:
    _index: int
    _state: int = 1


class Encoder(json.JSONEncoder):
    """Below a class of a dynamic module"""

    def __init__(self):
        super().__init__(indent=1)
        self._chunks = 3

    def _indent_text(self):
        return "mine"


class Slots:
    __slots__ = ("_index",)

    def __init__(self) -> None:
        self._index = 1


class File(lzma.LZMAFile):
    def _rest(self) -> bytes:
        return b"mine"

    def _packed(self, data: bytes) -> bytes:
        return b"mine too"


def store(x):
    x._index = 40
    return x._index


class Zipped(gzip.GzipFile):
    """CPython's LZMAFile has a _fp, its GzipFile has none"""

    def __init__(self, b: io.BytesIO) -> None:
        super().__init__(fileobj=b, mode="wb")
        self._fp = "mine"


def shape(n: object) -> str:
    match n:
        case Node(_index=1, _next=None):
            return "one"
        case Node(k, m):
            return f"{k} {m is None}"
        case _:
            return "none"


def main() -> None:
    for d in [Random(), Below()]:
        xs = [1, 2, 3]
        d.shuffle(xs)
        print([d.randrange(100) for _ in range(5)], xs, d.sample([1, 2, 3, 4], 2), d.gauss(0.0, 1.0))
        print(d._index, d._index_, d._next(), d._state, d._start(4), Random._start(5))
    a = Annotated()
    print(a._index, a._state, Annotated._state, a.random(), hasattr(a, "_index"), getattr(a, "_index"))
    setattr(a, "_index", 6)
    print(a._index, a.random())

    p = Place(4)
    n = Node(1)
    m = Node(_index=2, _next=n, _state="t")
    print(n, m, Place(1) < Place(1, 2))
    print(shape(n), shape(m), shape(3), m._start(), copy.copy(m), copy.deepcopy(m)._next)
    print([k for k, v in vars(n).items()], Place(_index=4), {Place(4): 1}[Place(4, 1)], Slots()._index)

    e = Encoder()
    print(e._chunks, e._indent_text(), e.encode([1, {"a": 2}]))
    b = Below()
    print(getattr(b, "_ind" + "ex"), getattr(b, "_ne" + "xt")(), store(b), store(n), b.random())

    name = "own_private_names_dynamic.xz"
    f = File(name, "wb")
    print(f.write(b"abc"), f._rest(), f._packed(b""))
    f.close()
    with lzma.open(name) as g:
        print(g.read())
    os.remove(name)

    b = io.BytesIO()
    z = Zipped(b)
    z.write(b"abc")
    print(z._fp, getattr(z, "_fp"), hasattr(f, "_fp"))
    z.close()
    print(gzip.decompress(b.getvalue()))


main()
