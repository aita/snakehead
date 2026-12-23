# SPDX-License-Identifier: MIT
"""A tuple display where a tuple with a union, a `T | None` or a base class among its items is
expected: None, a member's value and an object of a subclass as that item; `None if c else x` of
an x that may be None already."""
from dataclasses import dataclass


@dataclass(frozen=True)
class A:
    x: int


@dataclass(frozen=True)
class B:
    y: str


class Base:
    def name(self) -> str:
        return "base"


class Sub(Base):
    def name(self) -> str:
        return "sub"


def pair(k: int) -> tuple[str, int | None]:
    if k == 0:
        return ("a", None)
    return "b", k


def show(t: tuple[str, A | B | None]) -> str:
    name, v = t
    return f"{name}: {v}"


def maybe(k: int) -> tuple[A | B, str] | None:
    return None if k == 0 else (B("q"), "s") if k == 1 else (A(k), "t")


def main() -> None:
    print(pair(0), pair(3), show(("n", None)), show(("a", A(1))), show(("b", B("z"))))
    xs: list[tuple[int, A | B]] = [(1, A(2))]
    xs.append((2, B("w")))
    ys: list[tuple[str, str | None]] = [("k", None), ("l", "v")]
    ys.append(("m", None))
    ys.insert(0, ("i", None))
    d: dict[str, tuple[int, A | None]] = {"x": (1, None)}
    d["y"] = (2, A(5))
    d["z"] = (3, None)
    print(xs, ys, d)
    print(maybe(0), maybe(1), maybe(2))
    again = maybe(1)
    print(None if again is None else again[1], None if len(xs) > 0 else pair(3)[1])
    t: tuple[int | None, tuple[str, None | float]] = (None, ("n", None))
    print(t)
    t = (4, ("n", 2.5))
    print(t, t == (4, ("n", 2.5)))
    o: tuple[Base, list[A | B]] = (Sub(), [A(1), B("b")])
    print(o[0].name(), o[1])
    ob: list[tuple[int, Base | None]] = [(1, None), (2, Sub())]
    ob.append((3, Base()))
    ob.append((4, None))
    print([(n, None if b is None else b.name()) for n, b in ob])
    for a, c in ys:
        if c is None:
            print(a, "none")


if __name__ == "__main__":
    main()
