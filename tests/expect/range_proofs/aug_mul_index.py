# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 12
"""Kept by the range proofs (R1): ll[0] *= 0 in the loop's body."""


def f(xs: list[int]) -> int:
    ll = [xs]
    total = 0
    for i in range(len(xs)):
        ll[0] *= 0
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([10, 20, 30, 40]))


if __name__ == "__main__":
    main()
