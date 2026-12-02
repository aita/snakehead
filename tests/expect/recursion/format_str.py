# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through an f-string, whose default __format__ runs __str__."""


class Node:
    def __init__(self, n: int) -> None:
        self.n = n

    def __str__(self) -> str:
        if self.n <= 0:
            return "end"
        return f"<{Node(self.n - 1)}>"


def main() -> None:
    print(len(str(Node(10000000))))


if __name__ == "__main__":
    main()
