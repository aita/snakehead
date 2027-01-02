# snakehead: mode=python
"""A dynamic module whose hints are dropped, imported by a typed one."""


def width(xs: range) -> int:
    return len(xs)


def label(n: int):
    return f"<{n}>"
