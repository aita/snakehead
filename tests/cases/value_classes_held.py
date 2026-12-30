"""Classes that would be held by value but for a dataclass or a NamedTuple that holds them, whose own ==, hash() and text ask
theirs, and frozen dataclasses that would turn from objects to values with them (docs/design/value-classes.md)."""
from __future__ import annotations

from dataclasses import dataclass
from typing import NamedTuple


class V1:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


@dataclass
class B1:
    v: list[V1]
    n: int


def use1() -> None:
    v = V1(1)
    b = B1([v], 1)
    same = B1([v], 1)
    print(b == same)


class V2:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


@dataclass
class B2:
    v: tuple[V2, int]
    n: int


def use2() -> None:
    v = V2(1)
    b = B2((v, 2), 1)
    same = B2((v, 2), 1)
    print(b == same)


class V3:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


@dataclass
class B3:
    v: dict[str, V3]
    n: int


def use3() -> None:
    v = V3(1)
    b = B3({"a": v}, 1)
    same = B3({"a": v}, 1)
    print(b == same)


class V4:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


class B4(NamedTuple):
    v: list[V4]
    n: int


def use4() -> None:
    v = V4(1)
    b = B4([v], 1)
    same = B4([v], 1)
    print(b == same, b == b)


class V5:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


@dataclass(frozen=True)
class B5:
    v: V5
    n: int


def use5() -> None:
    v = V5(1)
    b = B5(v, 1)
    same = B5(v, 1)
    print(b in [b], [b].count(b), [b].index(b), same in [b])


class V6:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


@dataclass(frozen=True)
class B6:
    v: V6
    n: int


def use6() -> None:
    v = V6(1)
    b = B6(v, 1)
    same = B6(v, 1)
    print(len({b, b}), {b: 1}.get(b), same.n)


class V7:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


@dataclass(frozen=True)
class B7:
    v: V7
    n: int


def use7() -> None:
    v = V7(1)
    b = B7(v, 1)
    same = B7(v, 1)
    print((b, 1) == (b, 1), [b] == [b], same.n)


class V8:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


@dataclass(frozen=True)
class B8:
    v: V8
    n: int


def use8() -> None:
    v = V8(1)
    b = B8(v, 1)
    same = B8(v, 1)
    print(b == b, b == same)


class Plain:
    def __init__(self, x: int) -> None:
        self.x = x

    def get(self) -> int:
        return self.x


@dataclass(frozen=True)
class Is:
    v: Plain
    n: int


class NotEqual:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return isinstance(other, NotEqual) and self.x == other.x

    def __ne__(self, other: object) -> bool:
        return True


class Hashed:
    def __init__(self, x: int) -> None:
        self.x = x

    def __hash__(self) -> int:
        return self.x


@dataclass(frozen=True)
class Key:
    v: Hashed


class Hashed2:
    def __init__(self, x: int) -> None:
        self.x = x

    def __hash__(self) -> int:
        return self.x


@dataclass(frozen=True, eq=False)
class OwnKey:
    v: Hashed2

    def __hash__(self) -> int:
        return 7


class Setter:
    def __init__(self, x: int) -> None:
        self.x = x

    @property
    def y(self) -> int:
        return self.x

    @y.setter
    def y(self, y: int) -> None:
        print("set", y)


class Wide:
    """32 bytes, and 40 in the frozen dataclass that a list holds."""

    def __init__(self, a: float, b: float, c: float, d: float) -> None:
        self.a = a
        self.b = b
        self.c = c
        self.d = d


@dataclass(frozen=True)
class Wider:
    v: Wide
    n: int


class Good:
    def __init__(self, x: int) -> None:
        self.x = x


@dataclass(frozen=True)
class Turned:
    """An object as long as Good is one; a value with it."""

    v: Good
    n: int


def others() -> None:
    p = Is(Plain(1), 2)
    q = p
    print(p is q, p is Is(Plain(1), 2), p.v.get())
    v = NotEqual(1)
    print(v != v)
    h = Hashed(3)
    k = Key(h)
    print({k: 1}[k])
    o = OwnKey(Hashed2(3))
    print({o: 2}[o], OwnKey(Hashed2(3)) in {o: 2})
    s = Setter(1)
    s.y = 5
    print(s.y)
    ws = [Wider(Wide(1.0, 2.0, 3.0, 4.0), i) for i in range(3)]
    print(ws[1].v.d, ws[2].n)
    t = Turned(Good(4), 5)
    ts = [t, Turned(Good(6), 7)]
    print(ts[1].v.x, t.v.x + t.n)


def main() -> None:
    use1()
    use2()
    use3()
    use4()
    use5()
    use6()
    use7()
    use8()
    others()


main()
