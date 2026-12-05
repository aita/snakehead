"""Binds BASE, imports st_b, then defines total."""
BASE: int = 1
import st_b  # noqa: E402


def total() -> int:
    return BASE + st_b.EXTRA
