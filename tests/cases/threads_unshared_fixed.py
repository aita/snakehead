"""As threads_unshared_more, of a generic class below one instance of a generic class."""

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


class Sub[U](Base[int]):
    def __init__(self, u: U) -> None:
        super().__init__(1)
        self.u = u


def go(b: Base[int]) -> None:
    print(b.t)


def main() -> None:
    b: Base[int] = Sub(C(5))
    print(Free(1).n)
    t = Thread(target=go, args=(b,))
    t.start()
    t.join()


main()
