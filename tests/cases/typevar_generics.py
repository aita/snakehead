"""Generic functions and classes with TypeVar, ParamSpec, Generic and AnyStr, as written before Python 3.12."""
from collections.abc import Callable
from typing import AnyStr, Generic, Optional, ParamSpec, TypeVar

T = TypeVar("T")
K = TypeVar("K")
N = TypeVar("N", int, float)
P = ParamSpec("P")


class Animal:
    def __init__(self, name: str) -> None:
        self.name = name


class Dog(Animal):
    pass


A = TypeVar("A", bound=Animal)


def first(xs: list[T]) -> T:
    return xs[0]


def swap(p: tuple[T, K]) -> "tuple[K, T]":
    return p[1], p[0]


def double(x: N) -> N:
    return x + x


def named(a: A) -> A:
    print(a.name)
    return a


def joined(a: AnyStr, b: AnyStr) -> AnyStr:
    return a + b


class Box(Generic[T]):
    def __init__(self, x: T) -> None:
        self.x = x

    def get(self) -> T:
        return self.x

    def both(self, other: K) -> tuple[T, K]:
        return self.x, other


class Pair(Generic[K, T]):
    def __init__(self, k: K, v: Optional[T] = None) -> None:
        self.k = k
        self.v = v


class Named(Box[T]):
    def label(self) -> str:
        return "named"


def twice(f: Callable[P, T]) -> Callable[P, T]:
    def inner(*args: P.args, **kwargs: P.kwargs) -> T:
        f(*args, **kwargs)
        return f(*args, **kwargs)

    return inner


@twice
def show(a: int, b: str) -> str:
    print(a, b)
    return b




def main() -> None:
    print(first([1, 2]), first(["a"]), swap((1, "b")), double(2), double(1.5))
    print(named(Dog("rex")).name, joined("a", "b"), joined(b"a", b"b"))
    b = Box(3)
    print(b.get(), b.both("k"), Pair("k", 2).v, Pair[int, str](1).v, Named("n").get(), Named(1).label())
    print(show(1, "z"))


main()
