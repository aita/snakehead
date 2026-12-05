"""Imports itself, and calls its own function through the module."""
import loner


def once(n: int) -> int:
    return n + 1


def twice(n: int) -> int:
    return loner.once(loner.once(n))
