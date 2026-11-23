# error: 4:15: only int, float, bool, Enum and fixed-width constants are supported yet
from typing import Final

NAME: Final = "abc"


def main() -> None:
    print(NAME)


if __name__ == "__main__":
    main()
