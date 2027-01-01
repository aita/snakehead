# SPDX-License-Identifier: MIT
# snakehead: mode=python
# own_private_places.py in dynamic code
import random
from collections import Counter

_index = 5


class D(random.Random):
    def __init__(self) -> None:
        super().__init__(1)
        self._index = 3
        self.a = 1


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


def read(x: D) -> int:
    return x._index


def write(x: D) -> None:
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
    c = Counter("aab")
    for k, v in vars(c).items():
        print(k)
    try:
        print("{0._index}".format(random.Random(1)))
    except AttributeError as e:
        print(e)


main()
