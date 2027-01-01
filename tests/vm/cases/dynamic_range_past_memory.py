# snakehead: mode=python
# SPDX-License-Identifier: MIT
"""A list of a range that no list can hold: the error at once, not a loop until memory ends (SPEC.md 4.3)."""


class Index:
    def __init__(self, n):
        self.n = n

    def __index__(self):
        print("asked")
        return self.n


def extended(n):
    x = [1]
    x.extend(range(n))
    return x


def added(n):
    x = [1]
    x += range(n)
    return x


def sliced(n):
    x = [1]
    x[0:0] = range(n)
    return x


def held(n):
    r = range(n)
    return list(r)


def of_typed(n):
    x = [[1, 2]]
    x[0].extend(iter(range(n)))
    return x


WAYS = [
    ("nested", of_typed),
    ("list", lambda n: list(range(n))),
    ("from", lambda n: list(range(-n, n))),
    ("down", lambda n: list(range(n, 0, -3))),
    ("by 7", lambda n: list(range(0, n, 7))),
    ("reversed", lambda n: list(reversed(range(n)))),
    ("reversed by", lambda n: list(reversed(range(1, n, 2)))),
    ("spread", lambda n: [0, *range(n)]),
    ("sorted", lambda n: sorted(range(n))),
    ("iterator", lambda n: list(iter(range(n)))),
    ("extend", extended), ("+=", added), ("slice", sliced), ("held", held),
]


def attempt(f, n):
    try:
        return f(n)
    except (OverflowError, MemoryError) as e:
        return type(e).__name__


for name, f in WAYS:
    print(name, [attempt(f, n) for n in (-1, 0, 1, 8, 1 << 62, 1 << 63, 1 << 70)])
print(attempt(lambda n: list(range(Index(1), Index(n))), 4), attempt(lambda n: list(range(Index(1), Index(n))), 1 << 70))
print(any(range(1 << 62)))
for wrong in ("a", 1.5, None):
    try:
        print(list(range(wrong)))
    except TypeError as e:
        print(e)
