"""A property in a Protocol: a property of the class gives it, or a field, of its type or of a class below it"""
from dataclasses import dataclass
from typing import Protocol


class Animal:
    def __init__(self, sound: str) -> None:
        self.sound = sound


class Dog(Animal):
    pass


class Named(Protocol):
    @property
    def name(self) -> str:
        """what it is called"""

    @property
    def pet(self) -> Animal | None: ...

    def greet(self, n: int) -> str: ...


class Sized(Protocol):
    @property
    def size(self) -> int: ...


class NamedSized(Named, Sized, Protocol):
    pass


class Field:
    def __init__(self, name: str) -> None:
        self.name = name
        self.pet: Animal | None = None
        self.size = 1

    def greet(self, n: int) -> str:
        return "field " * n


class Property:
    def __init__(self) -> None:
        self.reads = 0

    @property
    def name(self) -> str:
        self.reads += 1
        return f"read {self.reads}"

    @property
    def pet(self) -> Animal | None:
        return Dog("woof")

    @property
    def size(self) -> int:
        if self.reads > 6:
            raise ValueError("too many reads")
        return self.reads

    def greet(self, n: int) -> str:
        return "property " * n


class Below(Property):
    @property
    def name(self) -> str:
        return "below " + super().name


@dataclass
class Data:
    name: str
    size: int
    pet: Animal | None = None

    def greet(self, n: int) -> str:
        return self.name * n


class Owner(Protocol):
    @property
    def animal(self) -> Animal: ...


class Kennel:
    def __init__(self) -> None:
        self.animal = Dog("wuff")


class House:
    @property
    def animal(self) -> Dog:
        return Dog("arf")


class Calls(Protocol):
    @property
    def callback(self) -> int: ...


class Cat:
    def __init__(self) -> None:
        self.name = "cat"
        self.pet = Dog("meow")

    def greet(self, n: int) -> str:
        return "cat " * n


class Callback:
    def __init__(self) -> None:
        self.callback = 5


def show(x: Named) -> None:
    pet = x.pet
    print(x.name, len(x.name), x.greet(2), None if pet is None else pet.sound)


def total(xs: list[NamedSized]) -> int:
    return sum(x.size for x in xs)


def sound(o: Owner) -> str:
    return o.animal.sound


def largest(a: Sized, b: Sized) -> int:
    return a.size if a.size > b.size else b.size


def stored(x: Named | None = None) -> str:
    return "nothing" if x is None else x.name


def main() -> None:
    for_all: list[Named] = [Field("f"), Property(), Below(), Data("d", 3), Cat()]
    for x in for_all:
        show(x)
    show(Field("g"))
    show(Below())
    both: list[NamedSized] = [Field("h"), Data("e", 4), Property()]
    print(total(both), [b.name for b in both], stored(both[2]), stored())
    print(sound(Kennel()), sound(House()), largest(Data("a", 1), Field("b")), largest(Data("a", 7), Property()))
    c: Calls = Callback()
    print(c.callback + 1)
    p = Property()
    s: Sized = p
    try:
        for _ in range(9):
            show(p)
            print(s.size)
    except ValueError as e:
        print(e)


main()
