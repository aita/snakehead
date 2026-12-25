"""As threads_unshared_more, of a type parameter that the class above has in a function's type only."""

from collections.abc import Callable
from threading import Thread


class C:
    def __init__(self, n: int) -> None:
        self.n = n


class Free:
    def __init__(self, n: int) -> None:
        self.n = n


class Base[T]:
    def __init__(self, t: T) -> None:
        self.t = t

    def look(self) -> int:
        return 0


class Pair[A](Base[list[A]]):
    def __init__(self, a: A) -> None:
        super().__init__([a])
        self.a = a


class Fn[U](Base[Callable[[U], int]]):
    def __init__(self, f: Callable[[U], int], u: U) -> None:
        super().__init__(f)
        self.u = u

    def look(self) -> int:
        f = self.t
        return f(self.u)


def num(c: C) -> int:
    return c.n


def go(b: Base[list[int]]) -> None:
    print(b.t)


def go2(b: Base[Callable[[C], int]]) -> None:
    print(b.look())


def main() -> None:
    print(Free(1).n)
    p: Base[list[int]] = Pair(3)
    f: Base[Callable[[C], int]] = Fn(num, C(4))
    ts = [Thread(target=go, args=(p,)), Thread(target=go2, args=(f,))]
    for t in ts:
        t.start()
        t.join()


main()
