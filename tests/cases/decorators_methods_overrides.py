"""An abstract decorated method without a body, and overrides that are not decorated."""

from abc import ABC, abstractmethod
from collections.abc import Callable


def loud[**P](f: Callable[P, str]) -> Callable[P, str]:
    def w(*args: P.args, **kwargs: P.kwargs) -> str:
        return f(*args, **kwargs) + "!"

    return w


class Base(ABC):
    @abstractmethod
    @loud
    def m(self, x: int) -> str: ...

    @abstractmethod
    @loud
    def n(self) -> str:
        raise NotImplementedError


class Impl(Base):
    def m(self, x: int) -> str:
        return str(x)

    @loud
    def n(self) -> str:
        return "n"


print(Impl().m(1), Impl().n())


def plus(f: Callable[["A", int], int]) -> Callable[["A", int], int]:
    def w(a: "A", x: int) -> int:
        return f(a, x) + 1

    return w


class A:
    @plus
    def m(self, x: int) -> int:
        return x


class B(A):
    def m(self, x: int, /) -> int:
        return super().m(x) * 10


class C(A):
    def m(self, x: int) -> int:
        return x * 100


for a in [A(), B(), C()]:
    print(a.m(2))
