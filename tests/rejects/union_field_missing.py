# error: 18:12: A | B has no attribute line: a field is read of a union where each member's class has it, and B has none
# SPDX-License-Identifier: MIT
from dataclasses import dataclass


@dataclass
class A:
    line: int


@dataclass
class B:
    column: int


def f(r: A | B) -> int:
    # (mypy: Item "B" of "A | B" has no attribute "line")
    return r.line


print(f(A(1)))
