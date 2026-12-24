"""A method call, an attribute and an assignment of one on a union whose members all have it."""
from dataclasses import dataclass


class A:
    def __init__(self) -> None:
        self.n = 1
        self.tag: int | str = "a"

    def m(self, k: int) -> int:
        return k

    def show(self, *xs: int, sep: str = "-") -> None:
        print("A", sep.join([str(x) for x in xs]))

    def kind(self) -> str:
        return "A"


class B:
    def __init__(self) -> None:
        self.n = 2
        self.tag = 5

    def m(self, k: int, times: int = 2) -> int:
        return k * times

    def show(self, *xs: int, sep: str = "+") -> None:
        print("B", sep.join([str(x) for x in xs]))

    def kind(self) -> int:
        return 7


@dataclass
class C:
    n: int

    def kind(self) -> float:
        return 1.5


def noisy(k: int) -> int:
    print("arg", k)
    return k


def make(b: bool) -> A | B:
    print("make")
    return B() if b else A()


def f(x: A | B) -> int:
    x.n += 1
    x.n = x.n * 10
    x.tag = x.n
    x.show(1, noisy(2), sep="/")
    return x.m(4) + x.n


def kinds(xs: list[A | B | C]) -> None:
    for x in xs:
        k = x.kind()
        print(k, x.n)
        if isinstance(x, (A, B)):
            print(x.m(3), x.tag)
        if not isinstance(x, A):
            x.n -= 5
            print(x.n)


def text(x: str | bytes) -> bool:
    return x.startswith("a") if isinstance(x, str) else x.startswith(b"a")


def both(x: str | bytes) -> str:
    y = x.strip().upper()
    return y if isinstance(y, str) else y.decode()


def emptied(x: dict[str, int] | list[int] | set[int]) -> bool:
    x.clear()
    return not isinstance(x, list) or not x


def last(x: dict[int, str] | list[str]) -> str:
    return x.pop(0)


def one(x: A | B | None) -> int:
    if x is None:
        return 0
    x.n = 3
    return x.n + x.m(1)


print(f(A()), f(B()))
make(True).show(noisy(1), noisy(2))
print(make(False).m(noisy(3)))
make(True).n = noisy(9)
kinds([A(), B(), C(9)])
print(text("abc"), text(b"b"), both(" ab c "), both(b" x "), emptied({"a": 1}), emptied([1, 2]), emptied({1, 2, 3}))
top: A | B = make(True)
top.n += 5
print(top.n, top.kind())
print(last({0: "d"}), last(["l", "m"]))
print(one(None), one(A()), one(B()))


class Pair:
    def __init__(self, left: A | B) -> None:
        self.left = left

    def step(self) -> int:
        self.left.n += 1
        self.left.show(self.left.n)
        return self.left.m(self.left.m(2))


print(Pair(A()).step(), Pair(B()).step())
