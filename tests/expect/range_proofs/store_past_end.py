# expect: IndexError: list assignment index out of range
# expect-cpython: IndexError
# expect-line: 9
"""Kept by the range proofs (R1): xs[i + 1] = ... under range(len(xs))."""


def f(xs: list[int]) -> int:
    for i in range(len(xs)):
        xs[i + 1] = xs[i]  # raises
    return 0


def main() -> None:
    print(f([1, 2, 3]))


if __name__ == "__main__":
    main()
