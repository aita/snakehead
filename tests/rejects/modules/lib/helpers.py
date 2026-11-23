"""A module the rejects in tests/rejects/modules import."""


def _secret() -> int:
    return 7


def double(x: int) -> int:
    return 2 * x
