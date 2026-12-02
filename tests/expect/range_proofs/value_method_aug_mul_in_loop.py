# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 23
"""Kept by the range proofs (R1): a value class's method that does ys *= 0, in a step -1 loop."""


from dataclasses import dataclass


@dataclass(frozen=True)
class V:
    k: int

    def shrink(self, ys: list[int]) -> int:
        ys *= 0
        return self.k


def f(xs: list[int]) -> int:
    v = V(1)
    total = 0
    for i in range(len(xs) - 1, -1, -1):
        total += v.shrink(xs) + xs[i]  # raises
    return total


def main() -> None:
    print(f([10, 20, 30, 40]))


if __name__ == "__main__":
    main()
