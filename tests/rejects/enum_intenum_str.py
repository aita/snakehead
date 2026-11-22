# error: 6:11: an IntEnum's values must be ints
from enum import IntEnum


class Level(IntEnum):
    LOW = "low"


def main() -> None:
    print(Level.LOW)


if __name__ == "__main__":
    main()
