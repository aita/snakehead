# error: 10:17: Color has no member BLUE
from enum import Enum


class Color(Enum):
    RED = 1


def main() -> None:
    print(Color["BLUE"])


if __name__ == "__main__":
    main()
