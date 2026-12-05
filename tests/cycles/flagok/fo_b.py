"""Reads fo_a.total through a function at its top."""
import fo_a


def current() -> int:
    return fo_a.total


seen: int = current()
print("fo_b: seen", seen)
