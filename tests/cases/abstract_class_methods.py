"""@abstractmethod under @classmethod, @property and @staticmethod."""

from abc import ABC, abstractmethod


class A(ABC):
    @classmethod
    @abstractmethod
    def make(cls) -> "A": ...

    @property
    @abstractmethod
    def p(self) -> int: ...

    @staticmethod
    @abstractmethod
    def s(x: int) -> int: ...


class B(A):
    def __init__(self) -> None:
        self.v = 1

    @classmethod
    def make(cls) -> "A":
        return cls()

    @property
    def p(self) -> int:
        return self.v

    @staticmethod
    def s(x: int) -> int:
        return x + 1


def use(a: A) -> None:
    print(a.p, a.s(3))


def main() -> None:
    use(B.make())
    use(B())
    print(B().make().p, B.s(5))


main()
