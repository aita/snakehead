"""Reads of names only an `if TYPE_CHECKING:` block imports: each read CPython
would run is warned of (always-raises), in a function never called too (the NameError comes
only if it runs); annotations, parameters, comprehension targets, a class body's own names and
an `except ... as` name inside its clause are not such reads."""
from dataclasses import dataclass
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    import math
    from math import pi, tau
    from string import Template


def never_called() -> float:
    return math.sqrt(2.0)


def annotated(t: "Template") -> Template | None:
    return t


def param(pi: float) -> float:
    return pi + sum([tau for tau in [1.0]], 0.0)


@dataclass
class Holder:
    pi: float = 2.0


try:
    raise ValueError("bad")
except ValueError as pi:
    print(pi)
print(param(1.0), Holder().pi)
print(pi)
