# error: 10:1: f() uses Color, which is defined only later in the module's top (line 13)
from enum import Enum


def f() -> int:
    return Color.RED.value


# CPython raises NameError here: f() reads Color.RED, and Color is defined below
R = f()


class Color(Enum):
    RED = 1


def main() -> None:
    print(R)


if __name__ == "__main__":
    main()
