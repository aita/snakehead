# error: 8:5: __str__ in an Enum is not supported yet
from enum import Enum


class Color(Enum):
    RED = 1

    def __str__(self) -> str:
        return "red"


def main() -> None:
    print(Color.RED)


if __name__ == "__main__":
    main()
