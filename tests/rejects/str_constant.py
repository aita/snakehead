# error: 4:15: a str constant must be a literal, or literals and str constants joined by +
from typing import Final

NAME: Final = "ab" * 5000


def main() -> None:
    print(NAME)


if __name__ == "__main__":
    main()
