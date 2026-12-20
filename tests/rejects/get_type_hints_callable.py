# error: 10:8: get_type_hints() of C: this annotation is not supported yet
"""get_type_hints() of a class with a Callable annotation: not supported yet."""
from collections.abc import Callable
from dataclasses import dataclass
from typing import get_type_hints


@dataclass
class C:
    f: Callable[[int], int]


h = get_type_hints(C)
