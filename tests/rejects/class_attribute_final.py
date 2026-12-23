# error: 11:1: Cannot assign to final attribute "LIMIT" of the class Counter
"""A Final attribute of a class is not assigned (mypy)."""

from typing import Final


class Counter:
    LIMIT: Final = 0


Counter.LIMIT = 1
