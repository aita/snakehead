"""An object of a class below a generic one, with a type parameter more, is given to a thread as the one above: the
object of that parameter's type is shared with it (Thread_types)."""

from collections.abc import Callable
from threading import Thread


class C:
    def __init__(self, n: int) -> None:
        self.n = n
        self.next: C | None = None


class Free:
    def __init__(self, n: int) -> None:
        self.n = n


class Base[T]:
    def __init__(self, t: T) -> None:
        self.t = t

    def look(self) -> int:
        return 0


class Sub[T, U](Base[T]):
    def __init__(self, t: T, u: U, f: Callable[[U], int]) -> None:
        super().__init__(t)
        self.u = u
        self.f = f

    def look(self) -> int:
        return self.f(self.u)


def num(c: C) -> int:
    c.next = C(3)
    return c.n


def go(b: Base[int]) -> None:
    print(b.look())


def main() -> None:
    b: Base[int] = Sub(1, C(5), num)
    print(Free(1).n)
    t = Thread(target=go, args=(b,))
    t.start()
    t.join()


main()
