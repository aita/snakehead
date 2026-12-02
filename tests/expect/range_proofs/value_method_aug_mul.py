# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 25
"""Kept by the range proofs (R1): a value class's method that does ys *= 0, between the alias and the loop."""


from dataclasses import dataclass


@dataclass(frozen=True)
class V:
    k: int

    def shrink(self, ys: list[int]) -> int:
        ys *= 0
        return self.k


def f(xs: list[int]) -> int:
    v = V(1)
    n = len(xs)
    t = v.shrink(xs)
    total = 0
    for i in range(n):
        total += xs[i] + t  # raises
    return total


def main() -> None:
    print(f([10, 20, 30, 40]))


if __name__ == "__main__":
    main()
