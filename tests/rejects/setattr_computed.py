# error: 8:13: an Any value must be narrowed before setattr() with a computed name of it
"""4.3: the receiver of a computed setattr() has a class type statically (an Any narrowed
to one)."""
from typing import Any


def f(x: Any, name: str) -> None:
    setattr(x, name, 3)
