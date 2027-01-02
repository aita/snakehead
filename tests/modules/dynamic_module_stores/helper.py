# snakehead: mode=python
"""A module whose names another one gives values."""

LIMIT = 3


def work(x):
    return x + 1


def use(x):
    return work(x), LIMIT
