# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What may fit a hint is tested when the program runs, and is no error (Hint_conflicts; tests/rejects/dynamic_hint_*.py
# have what cannot fit). What the test raises is Snakehead's: CPython checks no hint, so no value here conflicts.
from __future__ import annotations

from typing import Any


class P:
    x: int

    def __init__(self, x: int) -> None:
        self.x = x

    def add(self, n: int) -> int:
        self.x = self.x + n
        return self.x


class Near(P):
    pass


def f(n: int) -> int:
    return n + 1


def of(p: P | None) -> int:
    return 0 if p is None else p.x


def size(xs: list[int]) -> int:
    return len(xs)


# a name of several types, of which one fits
v = "a"
v = 1
print(f(v))
for w in [1, "b", None, 2]:
    if isinstance(w, int):
        print(f(w))

# a test that never holds
s = "a"
if isinstance(s, int):
    print(f(s))

# an Any that the program wrote
a: Any = 3
print(f(a))

# an object of a class below, None, an object of one of two classes
p = Near(5)
print(of(p), of(None))
p.x = v
print(p.add(v), p.x)
for o in [P(1), Near(2)]:
    print(o.add(3))

print(size([]), size([1, 2]))


# a method that something else hides: the object's own attribute, the class's below, another method
class S:
    def send(self, n: int) -> int:
        return n


class Given(S):
    def __init__(self, send):
        self.send = send


class Text(S):
    send = str


class Own(S):
    def send(self, n):
        return n * 2


def twice(w):
    return w * 2


def go(o, w):
    return o.send(w)


late = S()
late.send = twice
named = S()
setattr(named, "send", twice)
word = "a"
print(late.send(word), named.send(word), Given(twice).send(word), Text().send(word), go(Own(), word))
