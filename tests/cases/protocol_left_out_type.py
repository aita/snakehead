# SPDX-License-Identifier: MIT
# mypy: disable-error-code="abstract"
# A type[C] of a class that leaves out a method of its Protocol, called, makes an object of the class it is, one below that has it all
from abc import ABC, abstractmethod
from typing import Protocol


class P(Protocol):
    def m(self) -> int: ...


class Half(P):
    def twice(self) -> int:
        return 2 * self.m()

    @classmethod
    def new(cls) -> "Half":
        return cls()


class Full(Half):
    def m(self) -> int:
        return 4


class A(ABC):
    @abstractmethod
    def m(self) -> int: ...


class B(A):
    def m(self) -> int:
        return 5


def build(c: type[Half]) -> Half:
    return c()


def build_abc(c: type[A]) -> A:
    return c()


print(build(Full).twice(), build_abc(B).m(), Full.new().twice())
try:
    print(build_abc(A).m())
except TypeError as e:
    print(e)
