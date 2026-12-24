# The ClassVars of typed and of dynamic classes, read through an object by dynamic code.
from typing import ClassVar

import reads


class Range:
    LOW: ClassVar[int] = -5
    HIGH: ClassVar[int] = 2**40
    RATIO: ClassVar[float] = 1.5
    ON: ClassVar[bool] = True


class Narrow(Range):
    pass


def main() -> None:
    print(reads.of(Range()))
    print(reads.of(Narrow()))
    print(reads.own())


main()
