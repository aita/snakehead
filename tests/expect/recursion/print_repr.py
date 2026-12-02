# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through a list printed by the runtime, which runs its items' __repr__."""


class Node:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        if self.n <= 0:
            return "end"
        return f"{[Node(self.n - 1)]}"


def main() -> None:
    print([Node(10000000)])


if __name__ == "__main__":
    main()
