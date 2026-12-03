# expect: OverflowError: a u64 value above 2**63 - 1 does not fit in an int
"""A u64 that wrap_u64 gave a value above 2**63 - 1: CPython reads it back as an int, Snakehead
cannot (an int has 64 bits), so reading it is an OverflowError fault (documented)."""
from snakehead import u64, wrap_u64


def main() -> None:
    x: u64 = wrap_u64(-1)
    print(x)


if __name__ == "__main__":
    main()
