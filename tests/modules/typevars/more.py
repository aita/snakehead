# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""... by way of another module."""
from kinds import T, same


def twice(x: T) -> list[T]:
    return [same(x), same(x)]
