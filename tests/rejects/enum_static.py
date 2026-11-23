# error: 8:5: an Enum's method takes self first
from enum import Enum


class Color(Enum):
    RED = 1

    def first() -> "Color":
        return Color.RED


def main() -> None:
    print(Color.RED)


if __name__ == "__main__":
    main()
