# expect-helper
"""The host API under CPython: what hop.hpp does."""
from collections.abc import Callable


def call(f: Callable[[int], None], n: int) -> None:
    f(n)
