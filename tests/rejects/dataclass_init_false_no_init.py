# error: 8:1: @dataclass(init=False) without its own __init__ is not supported yet
"""@dataclass(init=False) with no __init__ of the class's own."""

from dataclasses import dataclass


@dataclass(init=False)
class C:
    x: int


def main() -> None:
    print(C())


if __name__ == "__main__":
    main()
