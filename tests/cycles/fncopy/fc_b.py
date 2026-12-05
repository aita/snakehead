"""A generator that imports fc_a.x inside itself."""
from collections.abc import Iterator

import fc_a  # noqa: F401


def gen() -> Iterator[int]:
    from fc_a import x
    print("first", x)
    yield 0
    print("second", x)
    yield 0
