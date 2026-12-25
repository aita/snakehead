"""isinstance() and a class pattern of a generic class below another generic one."""

from collections.abc import Callable


class Base[T]:
    def __init__(self, t: T) -> None:
        self.v = t

    def look(self) -> int:
        return 7


class Sub[T, U](Base[T]):
    def __init__(self, t: T, u: U) -> None:
        super().__init__(t)
        self.u = u


class Fixed[U](Base[int]):
    def __init__(self, u: U) -> None:
        super().__init__(1)
        self.u = u


class Lst[A](Base[list[A]]):
    def __init__(self, a: A) -> None:
        super().__init__([a])


class Fn[U](Base[Callable[[U], int]]):
    def __init__(self, f: Callable[[U], int], u: U) -> None:
        super().__init__(f)
        self.u = u


class Plain:
    pass


class G[U](Plain):
    def __init__(self, u: U) -> None:
        self.u = u


def num(s: str) -> int:
    return len(s)


def kind(b: Base[int] | None) -> str:
    if isinstance(b, Sub):
        return f"sub {b.look()}"
    if isinstance(b, (Fixed, Lst)):
        return f"fixed {b.look()}"
    return "none"


def main() -> None:
    a: Base[int] = Sub(1, "x")
    print(isinstance(a, Sub), isinstance(a, Fixed), isinstance(a, Base))
    b: Base[int] = Fixed("x")
    print(isinstance(b, Sub), isinstance(b, Fixed))
    c: Base[list[int]] = Lst(3)
    print(isinstance(c, Lst))
    d: Base[Callable[[str], int]] = Fn(num, "a")
    print(isinstance(d, Fn))
    e: Plain = G(3)
    print(isinstance(e, G))
    if isinstance(a, Sub):
        print("sub")
    match a:
        case Fixed():
            print("fixed")
        case Sub():
            print("match")
        case _:
            print("none")
    f: Base[int] | None = b
    print(isinstance(f, Sub), isinstance(f, Fixed), kind(a), kind(b), kind(None))
    print([isinstance(x, (Sub, Fixed)) for x in [a, b]])


main()
