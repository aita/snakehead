# error: 8:5: __lt__ in an Enum is not supported yet
from enum import Enum


class Color(Enum):
    RED = 1

    def __lt__(self, other: "Color") -> bool:
        return False


def main() -> None:
    print(Color.RED)


if __name__ == "__main__":
    main()
