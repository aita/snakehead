# error: 8:5: RED is a value of the class Color (line 6) and a method of it (line 8): not supported yet, give one of them another name
from enum import Enum


class Color(Enum):
    RED = 1

    def RED(self) -> int:
        return 7


def main() -> None:
    print(Color(1))


if __name__ == "__main__":
    main()
