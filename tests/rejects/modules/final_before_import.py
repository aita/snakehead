# error: 5:1: constant Y uses consts, which the import at line 6 binds only later
from typing import Final

# CPython raises NameError here: consts is imported below
Y: Final = consts.C + 1
from lib import consts  # noqa: E402


def main() -> None:
    print(Y)


if __name__ == "__main__":
    main()
