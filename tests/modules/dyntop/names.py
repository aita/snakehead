# snakehead: mode=python
"""A module whose top makes tuples and nothing else: its import allocates."""

SHORT = ("a", "bc")
MIXED = (1, "two", 3.0, None, b"five")


def named(i: int) -> str:
    return f"{SHORT} {MIXED[i]}"
