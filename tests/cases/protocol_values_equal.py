# SPDX-License-Identifier: MIT
# Values of a Protocol in a container are compared as the objects they were made from: the __eq__ of their class, or identity
from dataclasses import dataclass
from typing import Any, Protocol


class S(Protocol):
    def get(self) -> int: ...


class K:
    def get(self) -> int:
        return 1


class V:
    def __init__(self, n: int) -> None:
        self.n = n

    def get(self) -> int:
        return self.n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, V) and self.n == other.n

    def __hash__(self) -> int:
        return self.n


class Low(V):
    def __eq__(self, other: object) -> bool:
        if not isinstance(other, V):
            return False
        print("low")
        return self.n == other.n


class AnyOther:
    def get(self) -> int:
        return 9

    def __eq__(self, other: Any) -> bool:
        return isinstance(other, (K, AnyOther))


class Raising:
    def get(self) -> int:
        return 4

    def __eq__(self, other: object) -> bool:
        raise ValueError("no comparing")


class Named(S, Protocol):
    name: str


class Tag:
    def __init__(self, name: str) -> None:
        self.name = name

    def get(self) -> int:
        return len(self.name)


@dataclass
class Box:
    s: S
    n: int


def below(xs: list[S], x: Named) -> bool:
    return x in xs


def search(xs: list[S], x: S) -> None:
    try:
        print(x in xs, xs.count(x), xs.index(x))
    except ValueError as e:
        print(e)


def main() -> None:
    k = K()
    other = K()
    seen: list[S] = [k, other, k]
    print(seen.count(k), k in seen, K() in seen, seen.index(other))
    seen.remove(other)
    print(len(seen))
    vs: list[S] = [V(1), V(2), k]
    print(vs.count(V(2)), V(1) in vs, V(3) in vs, vs.index(V(2)))
    vs2: list[S] = [V(1), V(2), k]
    print(vs == vs2, seen == [k, k], vs != vs2)
    ks: S = k
    v1: S = V(1)
    v2: S = V(1)
    t = (ks, v1)
    t2 = (ks, v2)
    print(t == t2)
    d: dict[str, S] = {"a": k, "b": V(3)}
    d2: dict[str, S] = {"a": k, "b": V(3)}
    print(d == d2)
    print(Box(k, 1) == Box(k, 1), Box(V(1), 1) == Box(V(1), 1), Box(V(1), 1) == Box(V(2), 1))
    tt: tuple[S, ...] = (k, V(1))
    print(k in tt, V(1) in tt, V(2) in tt, tt.count(k))
    # the subclass's __eq__ first, one that takes any object, and one that raises
    ones: list[S] = [V(1), Low(1), AnyOther()]
    search(ones, V(1))
    search(ones, Low(1))
    search(ones, k)
    search([Raising()], Raising())
    # a value of a Protocol below another, stored as that one
    tag = Tag("a")
    named: list[Named] = [tag, Tag("a")]
    plain: list[S] = [n for n in named]
    print(below(plain, tag), below(plain, Tag("a")), tag in plain, plain.count(tag))
    some: list[S | None] = [None, k, V(2)]
    same: list[S | None] = [None, k, V(2)]
    other_order: list[S | None] = [k, None, V(2)]
    print(None in some, some == same, some == other_order)


main()
