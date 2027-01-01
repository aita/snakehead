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


def walk(n, path=None, out=None):
    if out is None:
        out = []
    path = path or []
    out.append(path + [n])
    if n > 0:
        walk(n - 1, path + [n], out)
    return out


print(walk(2))
