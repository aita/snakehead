# SPDX-License-Identifier: MIT
"""Parameters without hints whose default is None: a dict that a recursive function keeps its results in, and `x or {}`."""


def fib(n, memo=None):
    if memo is None:
        memo = {}
    if n in memo:
        return memo[n]
    memo[n] = n if n < 2 else fib(n - 1, memo) + fib(n - 2, memo)
    return memo[n]


print(fib(20))


class Tree:
    def __init__(self, kids=None, meta=None):
        self.kids = kids if kids is not None else []
        self.meta = meta or {}

    def add(self, k):
        self.kids.append(k)
        self.meta[k] = len(self.kids)


t = Tree()
t.add("a")
print(t.kids, t.meta)
