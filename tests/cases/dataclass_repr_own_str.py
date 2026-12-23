# SPDX-License-Identifier: MIT
# The repr of a dataclass that has a __str__ of its own is the generated one.
from dataclasses import dataclass


@dataclass
class A:
    x: int

    def __str__(self) -> str:
        return "A!"


@dataclass
class B:
    x: int

    def __str__(self) -> str:
        return "B!"


@dataclass
class C:
    x: int

    def __str__(self) -> str:
        return "C!"


def main() -> None:
    print(repr(A(1)))
    print(f"{B(1)!r}")
    print("%r" % C(1), C(2))


main()
