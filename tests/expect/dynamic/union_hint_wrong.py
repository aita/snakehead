# snakehead: dynamic
# expect: TypeError: expected list[Any] | None, got int
"""An untyped value where a hint is a union, of no member's type."""
from typing import Any


class Holder:
    def __init__(self, v):
        self.items: list[Any] | None = v if v else None


def give(k):
    return [None, [1], 5][k]


for k in range(3):
    print(Holder(give(k)).items)
