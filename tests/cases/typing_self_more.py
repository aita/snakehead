"""typing.Self in exceptions, NamedTuples, generic classes, closures and optional parameters."""
from collections.abc import Callable
from typing import NamedTuple, Self


class E(Exception):
    def tagged(self, t: str) -> Self:
        self.add_note(t)
        return self

    @classmethod
    def of(cls, n: int) -> Self:
        return cls("n", n)


class F(E):
    extra = 5


class P(NamedTuple):
    x: int
    y: int

    def swap(self) -> Self:
        return self._replace(x=self.y, y=self.x)


class Box[T]:
    def __init__(self, x: T) -> None:
        self.x = x
        self.n = 0

    def put(self, x: T) -> Self:
        self.x = x
        self.n += 1
        return self

    def both(self, other: Self) -> list[Self]:
        return [self, other]


class A:
    def __init__(self) -> None:
        self.v = 0

    def each(self, k: int) -> Self:
        def add(n: int) -> None:
            self.v += n
        f: Callable[[], Self] = lambda: self
        for i in range(k):
            add(i)
        return f()

    def pick(self, other: Self | None = None) -> Self:
        if other is None:
            return self
        if isinstance(other, B):
            print("B", other.w)
        return other if self.v == 0 else self

    def pair(self) -> tuple[Self, int]:
        return self, self.v


class B(A):
    w = 3

    def go(self) -> Self:
        return self.each(3).pick(self).pick()


def main() -> None:
    try:
        raise F.of(3).tagged("note")
    except F as e:
        print(e, e.extra)
    print(P(1, 2).swap())
    b = Box(3).put(4).put(5)
    print(b.x, b.n, len(b.both(Box(1))), Box[str]("a").put("b").x)
    print(B().go().v, B().each(2).w, A().pair()[1])


if __name__ == "__main__":
    main()
