"""Private names: `self.__x` in class C is `self._C__x`, as CPython mangles it, so a base's and a
subclass's `__x` are two fields; methods and dataclass fields too, and not dunder names."""
from dataclasses import dataclass
from typing import ClassVar


class P:
    __count: ClassVar[int] = 2

    def __init__(self) -> None:
        self.__priv = 3
        pass

    def get(self) -> int:
        return self.__priv + self.__helper()

    def __helper(self) -> int:
        return 100

    def __repr__(self) -> str:
        return f"P({self.__priv})"

    def count(self) -> int:
        return P.__count


class Q(P):
    def __init__(self) -> None:
        super().__init__()
        self.__priv = 4

    def get2(self) -> int:
        return self.__priv

    def __helper(self) -> int:
        return 200

    def peek(self, other: "Q") -> int:
        base: int = getattr(other, "_P__priv")   # (mypy does not mangle: getattr reads it)
        return other.__priv + base


class _Under:
    def __init__(self) -> None:
        self.__x = 7

    def x(self) -> int:
        return self.__x


@dataclass
class D:
    __a: int
    b: int = 2

    def total(self) -> int:
        return self.__a + self.b


def run() -> None:
    q = Q()
    print(q.get(), q.get2(), q.peek(Q()), q.count())
    print(getattr(q, "_P__priv"), getattr(q, "_Q__priv"), repr(q))
    print(_Under().x(), getattr(_Under(), "_Under__x"))
    d = D(5)
    print(d.total(), d)
    print(getattr(q, "_Q__priv"), hasattr(q, "_P__helper"))


run()
