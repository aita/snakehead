# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Fields of a class with hints that dynamic code reads: unions of classes, tuples of objects."""

from dataclasses import dataclass


@dataclass
class Num:
    value: int


@dataclass
class Neg:
    of: "Num | Neg | None"
    more: "tuple[Num | Neg, ...]"
    pair: "tuple[Num, int]"
    plain: tuple[int, ...]
    maybe: "tuple[Num, ...] | None"
    mixed: "Num | int | str | None"


def look(x):
    print(x.of, x.more, x.pair, x.plain, x.maybe, x.mixed)
    print(type(x.of).__name__, len(x.more), x.more == x.more, x.pair == x.pair)
    print(
        x.of is x.of, x.more[0] is x.more[0], x.pair[0] is x.more[0], x.mixed is x.mixed
    )
    print(isinstance(x.of, Num), isinstance(x.of, Neg), x.mixed is None)
    x.more[0].value += 10
    x.pair[0].value += 5
    if x.of is not None:
        x.of.value = 99
    for m in x.more:
        print(m)
    print({x.plain: 1}[(1, 2)])


def put(x, v):
    x.of = v
    x.mixed = v
    print(x.of is v, x.mixed is v, x)


n = Num(1)
g = Neg(n, (n, Num(2)), (n, 7), (1, 2), (n,), n)
look(g)
print(n, g)
a = g
look(a)
put(g, None)
put(g, Num(5))
