"""vars() of an object whose field holds one of a class defined after its own."""
from __future__ import annotations


class A:
    def __init__(self) -> None:
        self.n = 1
        self.b: B | None = None


class B:
    def __init__(self, a: A) -> None:
        self.a = a


def main() -> None:
    a = A()
    a.b = B(a)
    for k in vars(a):
        print(k)
    for k, v in vars(a.b).items():
        print(k)


main()
