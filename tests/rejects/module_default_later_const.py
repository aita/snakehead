# error: 6:1: the def statement of f uses Z, which is defined only later in the module's top (line 10)
from typing import Final


# CPython raises NameError when the def runs: Z is assigned below
def f(x: int = Z) -> int:
    return x


Z: Final = 2


def main() -> None:
    print(f())


if __name__ == "__main__":
    main()
