# error: 17:25: module variable NOREG read where the def or class statement runs (a default value): not supported yet; NOREG is Final, but its value is not a constant of literals, names and operators
"""A Final whose value is a call is a module variable: a default cannot read it yet; the
error says why, as the program makes NOREG Final already."""

from dataclasses import dataclass
from typing import Final


@dataclass(frozen=True)
class Reg:
    num: int


NOREG: Final = Reg(-1)


def encode(index: Reg = NOREG) -> int:
    return index.num


def main() -> None:
    print(encode())


if __name__ == "__main__":
    main()
