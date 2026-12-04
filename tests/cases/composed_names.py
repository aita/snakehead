"""A composed C++ name (an Enum's method Suit_str_, a generator method Foo_gen) is not the
spelling of a user's local: the locals _Suit_str and Foo_gen of the functions below must not
hide the functions they spell the same as."""
from collections.abc import Iterator
from enum import Enum


class Suit(Enum):
    HEARTS = 1
    SPADES = 2

    def __str__(self) -> str:
        return "suit " + self.name.lower()


class Foo:
    def gen(self) -> Iterator[int]:
        yield 1
        yield 2


def enum_case() -> str:
    _Suit_str = 1
    return str(Suit.HEARTS) + " " + str(_Suit_str)


def generator_case() -> int:
    Foo_gen = 5
    total = Foo_gen
    for x in Foo().gen():
        total += x
    return total


def main() -> None:
    print(enum_case())
    print(generator_case())


if __name__ == "__main__":
    main()
