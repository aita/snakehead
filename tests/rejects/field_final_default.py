# error: 17:14: module variable NOREG read where the def or class statement runs (a field's default): not supported yet; NOREG is Final, but its value is not a constant of literals, names and operators (a call is computed when the module is initialised), so it is a variable here: make the field with field(default_factory=lambda: NOREG), or default it to None and set it in __post_init__
"""A field's default reading a Final computed by a call (review): the advice fits a field."""

from dataclasses import dataclass
from typing import Final


@dataclass(frozen=True)
class Reg:
    num: int


NOREG: Final = Reg(-1)

@dataclass
class Slot:
    r: Reg = NOREG


def main() -> None:
    print(Slot())


if __name__ == "__main__":
    main()
