# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""What a NamedTuple class gives when a name holds it: its _make, _asdict, _replace and its own methods."""

from typing import NamedTuple


class Q(NamedTuple):
    a: int
    b: str = "x"

    def show(self):
        return f"{self.a}-{self.b}"


class R(Q):
    def show(self):
        return "R" + Q.show(self)


def go(c):
    f = c._make
    print(
        f([1, "z"]),
        c._fields,
        c.show(c(2)),
        c._asdict(c(3)),
        c._replace(c(4), a=5),
        type(f([1, "q"])).__name__,
    )
    for bad in ([1], [1, "a", 3]):
        try:
            print(c._make(bad))
        except TypeError as e:
            print(e)


go(Q)
go(R)


class M(Q):
    @classmethod
    def _make(cls, xs):
        return ("mine", xs)


m = M
print(
    m._make([1]),
    hasattr(m, "_asdict"),
    hasattr(m, "count"),
    list(map(Q._asdict, [Q(1), Q(2)])),
    Q.index(Q(1, "k"), "k"),
)
