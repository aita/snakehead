"""Imported by a function only (tests/modules/initorder): its functions read its variables, a
module its own top imports included."""
import sizes

WORDS: list[str] = ["one", "two"]


def longest() -> int:
    return max(len(w) for w in WORDS) + sizes.SIZE


def count() -> int:
    return len(WORDS) + longest()
