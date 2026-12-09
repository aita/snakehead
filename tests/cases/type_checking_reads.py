"""Reads of names only an `if TYPE_CHECKING:` block imports: CPython never binds
them, so each read raises NameError where it runs; Snakehead warns of it when it compiles and
raises the same NameError there. A name bound otherwise (a parameter, a
comprehension target, a lambda's parameter, a class body's field) is not such a read; an
`except ... as` name inside its clause neither (tests/warnings/type_checking_reads.py)."""
from dataclasses import dataclass
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    import math
    from string import Template
    from math import pi


def root() -> float:
    return math.sqrt(2.0)


def is_template(o: int | Template) -> bool:
    return isinstance(o, Template)


def half() -> float:
    print("before")
    return pi / 2.0


def make(s: str) -> "Template":
    return Template(s)


def cond(b: bool) -> float:
    return 1.0 if b else pi


try:
    print(root())
except NameError as e:
    print("NameError:", e)
try:
    print(half())
except NameError as e:
    print("NameError:", e)
try:
    print(is_template(1))
except NameError as e:
    print("NameError:", e)
try:
    print(make("a").template)
except NameError as e:
    print("NameError:", e)
print(cond(True))
try:
    print(cond(False))
except NameError as e:
    print("NameError:", e)
try:
    print(half())
except NameError as e:
    print("NameError:", e)


@dataclass
class Holder:
    pi: float = 2.0

    def get(self) -> float:
        return self.pi


print(Holder().get())


def scale(pi: float) -> float:
    return pi * 2.0


print(scale(1.5))
print([pi * 2.0 for pi in [1.0, 2.0]])
print(list(map(lambda pi: pi + 1.0, [1.0])))
