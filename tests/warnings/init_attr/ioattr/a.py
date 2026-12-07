"""Imports b before it defines size."""
import ioattr.b  # noqa: F401


def size(n: int) -> int:
    return n * 3
