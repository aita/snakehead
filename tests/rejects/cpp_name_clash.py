# error: 9:5: two definitions have the C++ name Suit_str_: rename one
"""An Enum's __str__ and a method str_ are both Suit_str_ in C++ (Cpp_shape.cpp_name_clash)."""
from enum import Enum


class Suit(Enum):
    HEARTS = "h"

    def __str__(self) -> str:
        return "suit " + self.value

    def str_(self) -> str:
        return "m"


def main() -> None:
    print(Suit.HEARTS, Suit.HEARTS.str_())


if __name__ == "__main__":
    main()
