"""Runs while a is at its import of b, so that LIMIT is not bound yet."""
import ioimp.a  # noqa: F401

WIDTH: int = 2
from ioimp.a import LIMIT  # noqa: E402

print(WIDTH * LIMIT)
