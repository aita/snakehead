"""Functions and a class decorated by another module's decorators, and a function decorated there."""

import decolib
import classreg
from decolib import inc, log, twice


@twice
def a(x: int) -> int:
    return x * 3


@decolib.twice
def b(x: int) -> int:
    return x - 1


@classreg.register
class K:
    def m(self, k: int) -> int:
        @twice
        def local(x: int) -> int:
            return x + k

        return local(0)


def main() -> None:
    print(classreg.names, a(1), b(1), inc(1), decolib.inc(5), log, K().m(4))


if __name__ == "__main__":
    main()
