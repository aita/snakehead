"""An int passed to a standard module's function takes no warning (CPython's C code converts it, so
nothing differs); an int passed to a user function's float parameter does."""

import math


def scale(v: float) -> float:
    return v * 2.0


def main() -> None:
    n = 4
    print(math.sqrt(2), math.sqrt(n), math.dist([1, 2], [4, 6]), math.fsum([1, 2.5]), math.fsum([n, 1]))
    print(scale(n))
    # known gap (COMPILER.md): called through a value the function's origin is lost, so it warns
    f = math.sqrt
    print(f(2))


if __name__ == "__main__":
    main()
