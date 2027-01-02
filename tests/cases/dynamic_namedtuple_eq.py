# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A NamedTuple with an __eq__ of its own is a tuple all the same, and so is a class below it
from typing import NamedTuple


class R(NamedTuple):
    a: int
    b: str = "b"

    def __eq__(self, o):
        return isinstance(o, tuple) and self[0] == o[0]

    def __ne__(self, o):
        return not self == o

    def __hash__(self):
        return hash(self[0])


class U(NamedTuple):
    a: int

    def __eq__(self, o):
        return True


def show(f):
    try:
        print(f())
    except (TypeError, IndexError) as e:
        print(type(e).__name__, e)


def main():
    mk, mu = [R, U]
    r, u = mk(1), mu(5)
    print(r, isinstance(r, tuple), len(r), r[1], r[-2], r[::-1], list(r), "b" in r, r + (2,), r * 2, r._fields, r._asdict())
    x, y = r
    print(x, y, r == mk(1, "z"), r != mk(1, "z"), r == mk(2), r == (1, 5), r == 1, {r: 1}[mk(1, "q")], hash(r) == hash(1))
    print(r < mk(2), sorted([mk(3), mk(2), mk(1)]), max(mk(3), mk(4)), r._replace(b="n"), "%s %s" % r, tuple(r), {*r} == {1, "b"})
    print(u == 3, isinstance(u, tuple), len(u), [*u])
    show(lambda: r[2])
    show(lambda: mk())


main()
