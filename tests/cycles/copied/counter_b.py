"""Imports count while counter_a is still initialising: the import copies 0."""
from counter_a import count

first: int = count


def current() -> int:
    return count
