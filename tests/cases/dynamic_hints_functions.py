# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Functions with hints as values of dynamic code: several whose parameters are of different classes in one field or list, one that returns
# something where a hint says `Callable[[T], None]`, a `-> None` that returns what another such one gives.
from typing import Callable


class A:
    def __init__(self, n: int) -> None:
        self.n = n


class B:
    def __init__(self, s: str) -> None:
        self.s = s


class Task:
    def __init__(self, fn, data):
        self.fn = fn
        self.data = data

    def run(self, x: int) -> int:
        return self.fn(x, self.data)


class Sched:
    def __init__(self) -> None:
        self.total = 0
        self.tasks: list[Task] = []

    def make(self, data, fn) -> None:
        self.tasks.append(Task(fn, data))

    def make_a(self) -> None:
        def fn(x: int, d: A) -> int:
            d.n += x
            self.total += d.n
            return d.n

        self.make(A(1), fn)

    def make_b(self) -> None:
        def fn(x: int, d: B) -> int:
            d.s += "x"
            self.total += len(d.s)
            return len(d.s)

        self.make(B("q"), fn)


s = Sched()
s.make_a()
s.make_b()
for i in range(5):
    for t in s.tasks:
        print(t.run(i))
print(s.total)


class Base:
    pass


class Cat(Base):
    def __init__(self) -> None:
        self.lives = 9


class Dog(Base):
    def __init__(self) -> None:
        self.tail = "wag"


class Puppy(Dog):
    pass


class Keeper:
    def __init__(self, animal, care):
        self.animal = animal
        self.care = care

    def go(self, n: int) -> int:
        return self.care(n, self.animal)


def cat(n: int, c: Cat) -> int:
    c.lives -= n
    return c.lives


def dog(n: int, d: Dog) -> int:
    d.tail += "!" * n
    return len(d.tail)


def one() -> Keeper:
    def inner(n: int, d: Dog) -> int:
        return -len(d.tail) * n

    return Keeper(Puppy(), inner)


ks = [Keeper(Cat(), cat), Keeper(Dog(), dog), one()]
print([k.go(2) for k in ks for _ in range(3)])


def pick(i: int) -> Base:
    return Cat() if i else Dog()


print(cat(1, pick(1)))
bad = Keeper(Dog(), cat)
try:
    bad.go(1)
except (TypeError, AttributeError) as e:
    print("error")


class Shelf[T]:
    def __init__(self) -> None:
        self.items: list[T] = []

    def each(self, fn: Callable[[T], None]) -> None:
        for x in self.items:
            fn(x)


class Table:
    def __init__(self) -> None:
        self.d: dict[int, str] = {}

    def remove(self, k: int) -> str | None:
        return self.d.pop(k, None)


table = Table()
for i in range(5):
    table.d[i] = str(i)
b: Shelf[int] = Shelf()
b.items += [1, 3, 9]
b.each(table.remove)
print(table.d)
seen: list[int] = []
b.each(lambda x: seen.append(x))
b.each(lambda x: seen.pop())
print(seen)


def shown(x: int) -> int:
    print("f", x)
    return x


b.each(shown)
