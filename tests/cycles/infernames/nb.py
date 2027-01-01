"""twice() calls what it is given."""
import na


def twice(f, n):
    return f(f(n))


def count() -> int:
    return len(na.items)
