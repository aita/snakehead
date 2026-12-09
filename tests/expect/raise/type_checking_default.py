# expect: NameError: name 'pi' is not defined
# expect-line: 14
# expect-cpython: NameError
"""A def's default that reads a name only an `if TYPE_CHECKING:` block imports:
the def statement raises NameError where it runs, as in CPython, with an always-raises warning."""
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from math import pi

print("top")


def area(r: float = pi) -> float:
    return r


print(area())
