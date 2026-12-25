# error: 16:9: Can't instantiate abstract class B without an implementation for abstract method 'p'
from abc import ABC, abstractmethod


class A(ABC):
    @property
    @abstractmethod
    def p(self) -> int: ...


class B(A):
    pass


def main() -> None:
    b = B()
    print(b.p)


main()
