"""Default values computed once, where the def or the class statement runs, and shared by the calls."""

from collections.abc import Callable
from dataclasses import dataclass

W = 3
H: int = W * 2


def noisy(n: int) -> int:
    print("computed", n)
    return n


class P:
    count = 0

    def __init__(self, n: int = W) -> None:
        self.n = n


@dataclass
class Item:
    name: str
    tags: list[str]


ORIGIN = P(1)


def f(w: int = W, h: int = H + 1) -> int:
    return w * 100 + h


def g(p: P = ORIGIN, *, q: "P | None" = P(50), k: int = noisy(1)) -> int:
    p.n += 1
    if q is not None:
        q.n += k
        return p.n + q.n
    return p.n


def h(xs: list[int] = [], d: dict[str, list[int]] = {"a": []}) -> int:
    xs.append(1)
    d["a"].append(len(xs))
    return len(xs) + len(d["a"])


class C:
    seen: list[str] = []

    def m(self, x: int = noisy(2), names: list[str] = ["first"]) -> list[str]:
        names.append(str(x))
        return names

    def n(self, item: Item = Item("i", [])) -> Item:
        item.tags.append(str(len(item.tags)))
        return item


class D(C):
    def m(self, x: int = noisy(3), names: list[str] = ["second"]) -> list[str]:
        return super().m(x, names) + super().m()


W = 9
H = 0


def late(w: int = W, tup: tuple[int, list[int]] = (W, [W]), up: Callable[[int], int] = lambda v: v + W) -> int:
    tup[1].append(w)
    return up(w) + len(tup[1])


print(f(), f(1), f(h=2), P().n)
print(g(), g(), g(P(9)), g(q=None), ORIGIN.n)
print(h(), h(), h([5]), h())
c = C()
print(c.m(), c.m(5), c.m(names=[]), c.n(), c.n() is c.n())
print(D().m(), D().m(), c.m())
W = 100
print(late(), late(1), late())


def recursive(n: int, acc: list[int] = []) -> list[int]:
    if n > 0:
        acc.append(n)
        recursive(n - 1)
    return acc


print(recursive(3), recursive(2), recursive(1, []))
