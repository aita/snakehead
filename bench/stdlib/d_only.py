# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What only dynamic code has: functools.partial, operator's getters, bisect with a key, asdict() of a class whose fields have two types."""
import bisect
import dataclasses
import functools
import itertools
import operator
import string

from harness import run

DATA = [i * 7919 % 10007 for i in range(1000)]
SORTED = sorted(DATA)


class Node:
    def __init__(self, name, children):
        self.name = name
        self.children = children


@dataclasses.dataclass(order=True)
class Item:
    rank: int
    name: str = "x"


def dataclasses_asdict(n: int) -> int:
    t = 0
    it = Item(1)
    for i in range(n):
        t += len(dataclasses.asdict(it))
    return t


def partial(n: int) -> int:
    f = functools.partial(pow, 2)
    t = 0
    for i in range(n):
        t += f(i % 10)
    return t


def bisect_key(n: int) -> int:
    ps = [(x, str(x)) for x in SORTED]
    t = 0
    for i in range(n):
        t += bisect.bisect_right(ps, i * 31 % 10007, key=lambda p: p[0])
    return t


def itemgetter_sort(n: int) -> int:
    a = [(i * 7919 % 1000, i) for i in range(1000)]
    t = 0
    for _ in range(n):
        t += sorted(a, key=operator.itemgetter(0))[3][1]
    return t


def attrgetter_sort(n: int) -> int:
    a = [Node(str(i * 7919 % 1000), []) for i in range(1000)]
    t = 0
    for _ in range(n):
        t += len(sorted(a, key=operator.attrgetter("name"))[3].name)
    return t


def cmp_to_key(n: int) -> int:
    t = 0
    data = [i * 7919 % 1000 for i in range(1000)]
    for _ in range(n):
        t += sorted(data, key=functools.cmp_to_key(lambda a, b: a - b))[5]
    return t


def chain_from(n: int) -> int:
    t = 0
    parts = [list(range(1000))[i:i + 10] for i in range(0, 1000, 10)]
    for _ in range(n):
        t += len(list(itertools.chain.from_iterable(parts)))
    return t


def template(n: int) -> int:
    s = string.Template("$who likes ${what}")
    t = 0
    for _ in range(n):
        t += len(s.substitute(who="tim", what="kung pao"))
    return t


def zip_longest(n: int) -> int:
    t = 0
    b = DATA[:900]
    for _ in range(n):
        for x, y in itertools.zip_longest(DATA, b, fillvalue=0):
            t += x - y
    return t


def starmap(n: int) -> int:
    t = 0
    ps = [(i, i + 1) for i in range(1000)]
    for _ in range(n):
        t += sum(itertools.starmap(operator.mul, ps))
    return t


run("partial", partial)
run("bisect(key=)", bisect_key)
run("sorted(itemgetter) /item", itemgetter_sort, 1000)
run("sorted(attrgetter) /item", attrgetter_sort, 1000)
run("sorted(cmp_to_key) /item", cmp_to_key, 1000)
run("chain.from_iterable /item", chain_from, 1000)
run("string.Template", template)
run("zip_longest /item", zip_longest, 1000)
run("starmap /item", starmap, 1000)
run("dataclasses.asdict", dataclasses_asdict)
