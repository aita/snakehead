"""Numbers at the edges: int / int is the exact quotient rounded (as CPython),
int and float compare exactly, and a float division by zero is a fault
(ZeroDivisionError) unless the divisor is a non-zero constant."""
from typing import Final

HALF: Final = 0.5


def ratio(a: int, b: int) -> float:
    return a / b


def main() -> None:
    big = 9007199254740993
    print(ratio(big, 3), ratio(18014398509481983, 9007199254740991), ratio(1, 3))
    print(big == 9007199254740992.0, big > 9007199254740992.0, 3 < 3.5, 2 == 2.0)
    x = 1.0
    print(x / 4.0, x * HALF, x / HALF)
    zero = 0.0
    print("before")
    print(x / zero)


if __name__ == "__main__":
    main()
