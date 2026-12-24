"""i64() of an int past 64 bits keeps its low bits, whether a literal or known at run time only."""
from snakehead.types import i64


def low(n: int) -> int:
    return int(i64(n))


def main() -> None:
    print(i64(2**64 + 7), i64(7), i64(-1))
    for n in [0, -5, 2**62, 2**63 - 1, -(2**63), 2**63, 2**64 + 7, -(2**64) - 9, 3**60]:
        print(low(n), low(n) + 1)


main()
