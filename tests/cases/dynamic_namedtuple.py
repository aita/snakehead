# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A NamedTuple class of dynamic code (its own methods, __eq__ and __hash__), as a tuple; a frozen
# dataclass, whose fields setattr() does not change
from dataclasses import dataclass
from typing import NamedTuple


@dataclass(frozen=True)
class F:
    a: object
    b: object = 0


class M(NamedTuple):
    x: object
    y: object = 2

    def total(self):
        return self.x + self.y

    def __str__(self):
        return "M!"


class Q(NamedTuple):
    k: object

    def __eq__(self, other):
        return True

    def __hash__(self):
        return 7


def t(f):
    try:
        print(f())
    except Exception as e:
        print(type(e).__name__, e)


def main():
    f, m, q = [F(3), M(1), Q(5)]
    t(lambda: f)
    t(lambda: setattr(f, "a", 9))
    t(lambda: f)
    t(lambda: (m.total(), str(m), m, tuple(m), m == (1, 2), m._replace(y=7).total(), m._asdict()))
    t(lambda: (q == 3, hash(q), q == (9,), (9,) == q, [q].index((8,))))
    t(lambda: M(1, [2]) == (1, [2]))
    t(lambda: hash([M(1, [2])][0]))
    t(lambda: m < (1, 3))
    t(lambda: sorted([[M(3)][0], (1, 9), m]))
    t(lambda: [M((1, M(4)))][0] == ((1, (4, 2)), 2))


main()
