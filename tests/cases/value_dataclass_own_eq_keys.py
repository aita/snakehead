"""As value_dataclass_own_eq.py, of what the verified interpreter has no part for: `==` of dicts by such keys, two keys of one
hash, an `X | None`."""
from __future__ import annotations

import math
from dataclasses import dataclass


@dataclass(frozen=True)
class Never:
    x: int

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


@dataclass(frozen=True)
class Signed:
    v: float

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Signed) and self.v == other.v and math.copysign(1.0, self.v) == math.copysign(1.0, other.v)

    def __hash__(self) -> int:
        return 2


def give(n: int) -> Never | None:
    return Never(n) if n else None


def main() -> None:
    n = Never(1)
    print({n: "two"} == {n: "two"}, {n: "two"} == {n: "three"}, {n} == {n})
    a, b = Signed(0.0), Signed(-0.0)
    print(len({a, b, a}), {a: 1, b: 2}[b], len({n, Never(1)}))
    o = give(1)
    print(o in [o], [o, None].index(o), [o] == [o], (o, 1) == (o, 1), give(0) in [o], give(1) in [o])


main()
