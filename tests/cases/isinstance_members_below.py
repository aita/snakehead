# SPDX-License-Identifier: MIT
# isinstance() and a TypeIs of a union, asked for a class that its members lie below: each of those (Check.isinstance_one)
from typing import TypeIs


class Animal:
    def __init__(self, name: str) -> None:
        self.name = name

    def sound(self) -> str:
        return "..."


class Dog(Animal):
    def sound(self) -> str:
        return "woof"


class Puppy(Dog):
    pass


class Cat(Animal):
    def sound(self) -> str:
        return "meow"


class Rock:
    def __init__(self) -> None:
        self.kg = 3


def is_animal(x: object) -> TypeIs[Animal]:
    return isinstance(x, Animal)


def named(x: object) -> TypeIs[Animal]:
    return isinstance(x, Animal) and len(x.name) > 0


def f(x: Dog | Cat | None) -> str:
    if isinstance(x, Animal):
        return x.name + x.sound()
    return "none"


def g(x: Dog | Cat | Rock | int) -> str:
    if is_animal(x):
        return x.name
    if isinstance(x, Rock):
        return str(x.kg)
    return str(x + 1)


def h(x: Dog | Rock) -> str:
    return x.sound() if named(x) else str(x.kg)


def one(x: Dog | None | int) -> str:
    if not isinstance(x, (Animal, int)):
        return "nothing"
    return x.name if isinstance(x, Animal) else str(x)


print(f(Dog("a")), f(Cat("b")), f(None), f(Puppy("p")))
print(g(Dog("a")), g(Rock()), g(4), g(Cat("c")), h(Puppy("q")), h(Rock()), one(Dog("d")), one(None), one(5))
