# SPDX-License-Identifier: MIT
"""An exception's args hold objects whose __repr__ and __str__ are their base class's."""
from dataclasses import dataclass


class B:
    def __repr__(self) -> str:
        return "B's repr"

    def __str__(self) -> str:
        return "B's str"


class C(B):
    pass


@dataclass
class D:
    n: int


class E(D):
    pass


def main() -> None:
    try:
        raise ValueError(C())
    except ValueError as e:
        print(e, repr(e))
    try:
        raise ValueError("m", E(3))
    except ValueError as e:
        print(e, repr(e))


if __name__ == "__main__":
    main()
