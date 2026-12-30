# SPDX-License-Identifier: MIT
"""Parameters whose default is None and which the body makes empty: a call that gives a value, or what the body puts in, says
what they hold."""


def gather(x, seen=None):
    if seen is None:
        seen = set()
    seen.add(x)
    return seen


print(gather(1), sorted(gather(2, {3})))


def alone(x, acc=None):
    if acc is None:
        acc = []
    acc.append(x)
    return acc


print(alone("a"))


def fib(n, memo=None):
    if memo is None:
        memo = {}
    if n in memo:
        return memo[n]
    memo[n] = n if n < 2 else fib(n - 1, memo) + fib(n - 2, memo)
    return memo[n]


print(fib(20))


def walk(n, path=None, out=None):
    if out is None:
        out = []
    path = path or []
    out.append(path + [n])
    if n > 0:
        walk(n - 1, path + [n], out)
    return out


print(walk(2))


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


def once(f=None):
    if f is None:
        return 0
    return f(1)


def inc(x):
    return x + 1


print(once(), once(inc))
