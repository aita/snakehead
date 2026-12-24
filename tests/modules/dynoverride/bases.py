# SPDX-License-Identifier: MIT
"""Typed classes that dynamic code derives from (dynoverride.py)."""


class Bad(Exception):
    pass


class Item:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        return f"Item({self.n})"


class Base:
    def ident(self, x: Item) -> Item:
        return x

    def count(self, n: int, step: int = 1) -> int:
        return n + step

    def name(self, x: Item | None) -> str:
        return "base"

    def note(self, text: str) -> None:
        print("base", text)

    def maybe(self, x: float) -> int | None:
        return None

    @property
    def size(self) -> int:
        return 1


def run(b: Base) -> None:
    print(
        b.ident(Item(1)),
        b.count(2),
        b.count(2, 5),
        b.count(2, step=7),
        b.name(None),
        b.maybe(1.5),
        b.size,
    )
    b.note("t")


def named(b: Base) -> str:
    try:
        return b.name(Item(4))
    except TypeError as e:
        return f"TypeError {e}"
    except ValueError as e:
        return f"ValueError {e}"


class T:
    def off(self) -> int | None:
        return None

    def f(self, n: int) -> object:
        return n

    def pair(self, n: int) -> tuple[int, str]:
        return n, "t"

    def names(self) -> list[str]:
        return ["t"]


class U(T):
    def off(self, k: int = 3) -> int:
        return k

    def __eq__(self, o: object) -> bool:
        return isinstance(o, U)

    def __hash__(self) -> int:
        return 7

    def __repr__(self) -> str:
        return "U"

    def __lt__(self, o: "U") -> bool:
        return self.off() < o.off()

    def __add__(self, n: int) -> int:
        return self.off() + n


def show(t: T) -> None:
    print(t.off(), t.f(2) is None, t.pair(3), t.names())


def same(a: U, b: U) -> None:
    try:
        print(a == b, hash(a), [a, b], {a: 1}, a < b, a + 1, sorted([a, b]), str(a))
    except Bad as e:
        print("Bad", e)
