# SPDX-License-Identifier: MIT
# own_private_names.py, of the places that take a name as text or by a Protocol, a class's body and a class in another
import random
from typing import Protocol

_index = 5


class D(random.Random):
    def __init__(self) -> None:
        super().__init__(1)
        self._index = 3
        self.a = 1


class HasIndex(Protocol):
    _index: int


class C:
    copy = _index
    _index = 7
    after = _index + 1

    def read(self) -> int:
        return _index


class Outer:
    class _index:
        def __init__(self) -> None:
            self.v = 7

    def make(self) -> int:
        return Outer._index().v


def read(x: HasIndex) -> int:
    return x._index


def write(x: HasIndex) -> None:
    x._index += 1


def ask(r: random.Random) -> None:
    print(hasattr(r, "_index"), getattr(r, "_index", 5))


def main() -> None:
    d = D()
    print("{0._index}".format(d), "{._index:>3}".format(d), "{x._index!r}".format(x=d))
    write(d)
    print(read(d), C.copy, C._index, C.after, C().read())
    print(Outer._index().v, Outer().make(), Outer._index.__name__)
    ask(d)
    ask(random.Random(1))
    for k, v in vars(d).items():
        if k != "gauss_next":  # (which ours has not)
            print(k)


main()
