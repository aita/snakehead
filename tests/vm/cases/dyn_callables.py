# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A function of dynamic code given to typed code that calls it: as a parameter, an optional one, kept in a field; it
# gets and gives values of the hint's types, and comes back as itself
from collections.abc import Callable
from dataclasses import dataclass


def twice(f: Callable[[int], int], x: int) -> int:
    return f(f(x)) + 1


def join(f: Callable[[str, float], str], xs: list[str]) -> str:
    return ", ".join([f(x, 0.5) for x in xs])


def each(f: Callable[[int], None], n: int) -> None:
    f(n)
    f(n + 1)


def maybe(f: Callable[[list[int]], int] | None) -> int:
    return -1 if f is None else f([1, 2, 3])


def compose(f: Callable[[int], int], g: Callable[[int], int]) -> Callable[[int], int]:
    return lambda n: g(f(n))


def higher(f: Callable[[Callable[[int], int]], int]) -> int:
    return f(lambda n: n * 7)


def back(f: Callable[[int], int]) -> Callable[[int], int]:
    return f


def pair(f: Callable[[tuple[int, str]], tuple[str, int]]) -> str:
    a, b = f((3, "z"))
    return a * b


@dataclass
class Button:
    on: Callable[["Button", str], bool]
    name: str

    def press(self, how: str) -> bool:
        return self.on(self, how)


def add(n):
    return n + 1


def total(xs):
    return sum(xs)


def bad(n):
    return "x"


def fails(n):
    raise KeyError(n)


def none(n):
    return None


class Adder:
    def __init__(self, k):
        self.k = k

    def __call__(self, n):
        return n + self.k

    def by(self, n, m=5):
        return n * self.k + m


seen = []
dyn = [twice, join, each, maybe, compose, higher, back, pair, Button]
twice_, join_, each_, maybe_, compose_, higher_, back_, pair_, Button_ = dyn
print(
    twice_(add, 1),
    twice_(lambda n: n * 2, 3),
    twice_(Adder(4), 1),
    twice_(Adder(4).by, 1),
    twice_(abs, -3),
)
print(join_(lambda s, x: s + str(x), ["a", "b"]))
each_(seen.append, 4)
each_(lambda n: seen.append(-n), 6)
print(seen)
print(maybe_(None), maybe_(total), maybe_(len))
print(compose_(add, add)(5), compose_(add, lambda n: n * n)(5))
print(higher_(lambda g: g(6)), higher_(lambda g: g(g(1))))
print(back_(add) is add, back_(add)(1), back_(back_(add)) is add)
print(pair_(lambda t: (t[1], t[0])))
b = Button_(lambda b, how: b.name == how, "ok")
print(b.press("ok"), b.press("no"))
for f in (bad, none):
    try:
        print(twice_(f, 1))
    except TypeError:
        print("TypeError")
try:
    twice_(fails, 9)
except KeyError as e:
    print("KeyError", e)
