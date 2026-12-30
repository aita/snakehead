# SPDX-License-Identifier: MIT
"""functools.cache and lru_cache on functions and methods without hints: their types are found first (Syntax.Memo)."""
from functools import cache, lru_cache


@cache
def fib(n):
    return n if n < 2 else fib(n - 1) + fib(n - 2)


@lru_cache(maxsize=2)
def join(a, b="x"):
    print("made", a, b)
    return a + b


class Grid:
    def __init__(self, w):
        self.w = w

    @cache
    def paths(self, r, c):
        if r == 0 or c == 0:
            return 1
        return self.paths(r - 1, c) + self.paths(r, c - 1)


print(fib(50), join("a"), join("a"), join("b", "c"), join("d"), join("a"))
print(Grid(3).paths(3, 4))
print(fib.cache_info(), join.cache_info().hits)
fib.cache_clear()
