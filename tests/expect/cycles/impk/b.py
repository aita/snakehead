"""Calls limit() at its top, which imports LIMIT from impk.a."""


def limit() -> int:
    from impk.a import LIMIT
    return LIMIT


print(limit())
