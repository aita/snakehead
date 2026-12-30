# error: 12:16: super().m of an abstract method without a body: it gives None in CPython, no int (as mypy: give A.m a body)
from abc import ABC, abstractmethod


class A(ABC):
    @abstractmethod
    def m(self) -> int: ...


class C(A):
    def m(self) -> int:
        return super().m()


print(C().m() + 1)
