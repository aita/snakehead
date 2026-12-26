# snakehead: dynamic
"""A dynamic module whose hints are dropped, imported by a typed one."""


def width(xs: range) -> int:
    return len(xs)


def label(n: int) -> int:
    return f"<{n}>"
