# expect: OverflowError: a u64 value above 2**63 - 1 does not fit in an int
"""A u64 above 2**63 - 1 made a plain int with int(x): CPython gives the int, Snakehead cannot
yet (an int has 64 bits until it has arbitrary precision, specification 3.3), so it is an
OverflowError fault (documented). Printed, compared or computed with as a u64, the whole range
works (tests/cases/fixed_wrap.py)."""
from snakehead.types import u64


def main() -> None:
    x = ~u64(0)
    print(x)
    n = int(x)
    print(n)


if __name__ == "__main__":
    main()
