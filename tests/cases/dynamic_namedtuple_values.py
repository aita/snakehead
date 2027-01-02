# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A NamedTuple and a dataclass made through values of their classes; a NamedTuple's own methods as values
from dataclasses import dataclass, field
from typing import Any, NamedTuple


class P(NamedTuple):
    a: int
    b: Any = None


@dataclass(order=True)
class Q:
    k: int
    items: Any = field(default_factory=list, compare=False)

    def __iadd__(self, o):
        self.items += o
        return self

    def __contains__(self, x):
        return x in self.items

    def __getitem__(self, i):
        return self.items[i]

    def __len__(self):
        return len(self.items)


def tryit(f, *a, **k):
    try:
        r = f(*a, **k)
    except Exception as e:
        r = (type(e).__name__, str(e))
    print(r)
    return r


def main():
    mk, mq = [P, Q]
    MK = mk
    q = mq(1, [])
    q += [1, 2]
    q += (3,)
    print(q, 3 in q, q[-1], len(q), bool(mq(2, [])), list(q), max(mq(1, []), mq(3, []), mq(2, [])))
    d = {"p": mk(1, [q]), "q": q}
    a, (b,) = d["p"]
    b += "xy"
    print(a, b, d["p"].b[0] is d["q"], d["q"].items)
    print(mk(1) < mk(2), mk(1, 2) == (1, 2), (1, 2) == mk(1, 2), {mk(1, 2): 3}[(1, 2)], mk(1) + (4,), mk(3) * 2, mk(5, 6)[::-1])
    print(sorted([mk(2, 1), (1, 5), mk(1, 4)]), mk(*[1, "b"]), mk(**{"a": 1, "b": 2}), len(mk(1)), 1 in mk(1))
    print("%s %s" % mk(1, 2), "{0.a}{0}".format(mk(1, 2)), f"{mk(1, 2)!s:>12}|")
    tryit(MK)
    tryit(MK, 1, 2, 3)
    tryit(MK, 1, a=2)
    tryit(MK, 1, c=2)
    tryit(lambda: mk(1)[2])
    tryit(lambda: mk(1).c)
    tryit(lambda: mk(1) + [1])
    tryit(lambda: mk(1) < 3)
    tryit(lambda: q["a"])
    tryit(lambda: mq(1, []) < mk(1))
    tryit(lambda: hash(q))
    tryit(mk(1)._replace, a=9, b=8)
    tryit(mk(1)._replace, z=9)
    tryit(mk(1, 2)._asdict)
    tryit(mk(1, 2).index, 2)
    tryit(mk(1, 2).index, 7)
    tryit(lambda: isinstance(mk(1), tuple))
    print(list(zip(mk(1, 2), mk(3, 4))), [*mk(1, 2)], {**mk(1, 2)._asdict()}, dict([mk(6, "v")]), set(mk(1, 1)), tuple(mk(1, 2)), type(tuple(mk(1, 2))).__name__)
    r = mk(1, 2)._replace
    print(r(a=5), r.__name__, hasattr(mk(1), "_asdict"), getattr(mk(1), "_other", None), list(map(mk(1, 1).count, [1, 2])))
    x, y = mk(7, 8)
    for i, (m, n) in enumerate([mk(1, 2), mk(3, 4)]):
        print(i, m, n, x, y)


main()
