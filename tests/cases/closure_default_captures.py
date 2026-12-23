# SPDX-License-Identifier: MIT
# Default arguments of a nested function that captures: in a method its body is defined after the
# class, and the defaults stand once, in the declaration.
class Base:
    def __init__(self) -> None:
        self.k = 1
        self.name = "b"

    def go(self) -> int:
        def num(n: int, yellow: int = 0) -> int:
            return n + yellow + self.k

        return num(12) + num(1, 2) + num(1, yellow=3)

    def texts(self, extra: str) -> str:
        def show(n: int, sep: str = ", ", *, end: str = "!", f: float = 0.5, o: int | None = None) -> str:
            n = n + 1
            return f"{self.name}{extra}{n}{sep}{f}{o}{end}"

        return show(1) + show(2, "-") + show(3, end="?", o=4)

    def made(self) -> int:
        def outer(a: int = 2) -> int:
            def inner(b: int = 3) -> int:
                return a * b + self.k

            return inner() + inner(4)

        return outer() + outer(5)

    @classmethod
    def cm(cls, q: int) -> int:
        def h(z: int = 4) -> int:
            return z + q

        return h() + h(1)


class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v

    def get(self, n: int) -> list[T]:
        def rep(m: int = 2) -> list[T]:
            return [self.v] * (m + n)

        return rep() + rep(1)


b = Base()
print(b.go(), b.texts("x"), b.made(), Base.cm(1))
print(Box("a").get(1), Box(3).get(0))
