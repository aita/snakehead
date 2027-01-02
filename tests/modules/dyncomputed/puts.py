# SPDX-License-Identifier: MIT
# snakehead: mode=python
class Up:
    def twice(self, n: int = 1, *, by: int = 2) -> int:
        return n * by

    def again(self) -> int:
        return self.twice(5)


def other(n=5, by=7):
    return n + by


def put(o, n):
    setattr(o, n, other)
