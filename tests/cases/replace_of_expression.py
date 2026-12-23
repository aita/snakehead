# SPDX-License-Identifier: MIT
"""dataclasses.replace() of a field, a call, an element: evaluated once, before the changes, its other
fields read after them."""
from dataclasses import dataclass, replace


@dataclass(frozen=True)
class A:
    x: int
    y: str


@dataclass
class H:
    a: A
    b: "H | None"


def mk() -> A:
    print("mk")
    return A(1, "q")


h = H(A(1, "z"), None)
print(replace(h.a, x=3), replace(mk(), y="w"), replace([h][0], a=A(9, "")), h)


def ch(h: H) -> H:
    h.a = A(100, "changed")
    return h


def later(h: H) -> int:
    h.a = A(50, "later")
    return 5


print(replace(ch(h).a, x=later(h)), h)
hh = H(A(1, "a"), H(A(2, "b"), None))
if hh.b is not None:
    print(replace(hh.b, a=replace(hh.b.a, y="new")), replace(replace(hh.a, x=8), y="both"))
