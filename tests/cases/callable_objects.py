"""Objects whose class has a __call__: called, and given where a Callable is expected."""
from typing import Callable


class Add:
    def __init__(self, n: int) -> None:
        self.n = n

    def __call__(self, x: int, y: int = 0) -> int:
        self.n += 1
        return x + y + self.n


class Shout:
    def __call__(self, s: str) -> str:
        return s.upper()


class Whisper(Shout):
    def __call__(self, s: str) -> str:
        return s.lower()


class Holder:
    def __init__(self, a: Add, f: Callable[[str], str]) -> None:
        self.a = a
        self.f = f


def apply(f: Callable[[int], int]) -> int:
    return f(1)


def make(n: int) -> Add:
    print("make", n)
    return Add(n)


def either(g: Add | Callable[[int], int]) -> int:
    return g(100)


a = Add(3)
print(a(1), a(1, y=2), a(1, 2), apply(a), a.n)
print(make(5)(1), a.__call__(4))


def main() -> None:
    s: Shout = Whisper()
    h = Holder(Add(10), s)
    print(h.a(5), h.f("Abc"), s("Xyz"))
    hs: list[Callable[[str], str]] = [Shout(), Whisper(), s]
    print([f("Mixed") for f in hs])
    print(list(map(h.a, [1, 2])), sorted(["b", "A", "c"], key=Whisper()))
    print(list(filter(lambda x: x > 1, [1, 2, 3])))
    m: Add | None = Add(1)
    if m is not None:
        print(m(1))
    print(either(Add(1)), either(lambda x: x + 1))
    g: Callable[[int, int], int] = make(7)
    print(g(1, 2), g(1, 2))


main()
