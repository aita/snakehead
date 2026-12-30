# SPDX-License-Identifier: MIT
# A generic Protocol given its argument, Source[int]: a Protocol of its own (Types.protocol_instance), of classes and of instances
# of generic classes
from typing import Protocol


class Source[T](Protocol):
    """Something that gives Ts"""

    def get(self) -> T: ...

    def put(self, x: T, times: int = 1) -> int: ...


class Named[K, V](Protocol):
    key: K

    @property
    def value(self) -> V: ...


class Animal:
    def __init__(self, name: str) -> None:
        self.name = name


class Dog(Animal):
    pass


class Ints:
    def __init__(self) -> None:
        self.xs = [1, 2]

    def get(self) -> int:
        return self.xs[-1]

    def put(self, x: int, times: int = 1) -> int:
        for _ in range(times):
            self.xs.append(x)
        return len(self.xs)


class Kennel:
    def __init__(self) -> None:
        self.dog = Dog("Rex")
        self.key = "k"
        self.value = [1.5]

    def get(self) -> Dog:
        return self.dog

    def put(self, x: Dog, times: int = 1) -> int:
        self.dog = x
        return times


class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v

    def get(self) -> T:
        return self.v

    def put(self, x: T, times: int = 1) -> int:
        self.v = x
        return times


def total(s: Source[int], n: int) -> int:
    s.put(n, times=2)
    return s.get() + s.put(5)


def dog(s: Source[Dog]) -> str:
    return s.get().name


def named(x: Named[str, list[float]]) -> str:
    return x.key + str(x.value)


def main() -> None:
    print(total(Ints(), 7), dog(Kennel()), named(Kennel()))
    xs: list[Source[int]] = [Ints(), Box(3)]
    print([s.get() for s in xs], [s.put(4) for s in xs], total(xs[1], 9), total(Box(1), 2))
    s: Source[str] | None = None
    print(s is None)
    s = Box("a")
    s.put("b")
    print(s.get(), dog(Box(Dog("Fido"))))


main()
