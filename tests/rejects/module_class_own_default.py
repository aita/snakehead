# error: 5:1: the class statement of Color uses Color itself, which is bound only when the class statement ends
from enum import Enum


class Color(Enum):
    RED = 1

    # CPython raises NameError when the class statement runs: Color is not bound yet
    def other(self, c: "Color" = Color.RED) -> int:
        return c.value


def main() -> None:
    print(Color.RED.other())


if __name__ == "__main__":
    main()
