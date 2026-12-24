# SPDX-License-Identifier: MIT
# `return NotImplemented` in __eq__ where the operands are of one family: CPython asks the other
# operand's method then, and compares by identity where that declines too.
from dataclasses import dataclass


class Animal:
    def __init__(self, name: str) -> None:
        self.name = name

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Animal):
            return NotImplemented
        return self.name == other.name

    def __hash__(self) -> int:
        return hash(self.name)


class Dog(Animal):
    def __init__(self, name: str, breed: str) -> None:
        super().__init__(name)
        self.breed = breed

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Dog):
            return NotImplemented
        return self.name == other.name and self.breed == other.breed

    def __hash__(self) -> int:
        return hash(self.name)


class Cat(Animal):
    pass


class Draft:   # compared only once it has a number
    def __init__(self, n: int | None) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        print("eq", self.n, end="; ")
        if not isinstance(other, Draft) or self.n is None:
            return NotImplemented
        return self.n == other.n


class Odd:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Odd) and self.n == other.n

    def __ne__(self, other: object) -> bool:
        if not isinstance(other, Odd) or self.n == 0:
            return NotImplemented
        return True


@dataclass
class Pen:
    animal: Animal
    number: int


class Kennel(Dog):
    def __eq__(self, other: object) -> bool:
        return super().__eq__(other)

    def __hash__(self) -> int:
        return 1


def main() -> None:
    rex, dog, pug, cat = Animal("rex"), Dog("rex", "lab"), Dog("rex", "pug"), Cat("rex")
    all_: list[Animal] = [rex, dog, pug, cat, Kennel("rex", "lab")]
    for a in all_:
        print([a == b for b in all_], [a != b for b in all_])
    print(rex == dog, dog == rex, dog != rex, dog == pug, dog != pug)
    dogs: list[Animal] = [dog]
    print(rex in dogs, all_.index(dog), all_.count(pug), [rex, dog] == [dog, rex], [dog] == [pug])
    print((rex, 1) == (dog, 1), Pen(rex, 1) == Pen(dog, 1), Pen(dog, 1) == Pen(pug, 1))
    owners: dict[Animal, int] = {dog: 1}
    print(rex in owners, pug in owners, owners.get(cat), len({rex, dog, pug}))
    none, other, one = Draft(None), Draft(None), Draft(1)
    print(none == none, none == other, none != none, none != other)
    print(none == one, one == none, one == Draft(1), one != none)
    print(none in [none], none in [other], [none].index(none))
    o, z = Odd(1), Odd(0)
    print(o != z, z != o, z != z, z != Odd(0), o != o)


main()
