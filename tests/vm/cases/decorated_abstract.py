"""A decorated abstract method: what is around one that returns None runs by super()."""

from abc import ABC, abstractmethod
from collections.abc import Callable


def log[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def w(*args: P.args, **kwargs: P.kwargs) -> R:
        print("in", f.__name__)
        r = f(*args, **kwargs)
        print("out", f.__name__)
        return r

    return w


class Base(ABC):
    @abstractmethod
    @log
    def go(self) -> None:
        pass

    @abstractmethod
    @log
    def dots(self) -> "None": ...

    @abstractmethod
    @log
    def doc(self, n: int) -> None:
        """Said."""

    @abstractmethod
    @log
    def size(self) -> int: ...


class Sub(Base):
    def go(self) -> None:
        super().go()
        print("sub go")

    def dots(self) -> None:
        super().dots()

    @log
    def doc(self, n: int) -> None:
        super().doc(n)
        print("doc", n)

    def size(self) -> int:
        return 3


s: Base = Sub()
s.go()
s.dots()
s.doc(4)
print(s.size())
