# expect: NameError: name 'ABC' is not defined
# expect-line: 14
# expect-cpython: NameError
"""A class whose base only an `if TYPE_CHECKING:` block imports: the class
statement raises NameError where it runs, as in CPython, with an always-raises warning."""
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from abc import ABC

print("top")


class Shape(ABC):
    pass


print("not reached")
