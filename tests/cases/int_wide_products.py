"""Products of an int with a 64-bit operand keep its value.

C++'s Int * int overload once took a literal above 2**31 - 1, a range counter or a constant
narrowed to 32 bits.
"""

from typing import Final

GOLDEN: Final = 2654435761


def mix(seed: int) -> int:
    return (seed * 2654435761) % 4294967296


def main() -> None:
    x = 3
    print(x * 2654435761, 2654435761 * x, x * -2654435761)
    print(x * GOLDEN, GOLDEN * x)
    print(mix(1), mix(12345))
    for i in range(3000000000, 3000000002):
        print(i * x, x * i, 3 * i, i * 3)


if __name__ == "__main__":
    main()
