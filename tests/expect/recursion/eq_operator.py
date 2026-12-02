# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through ==, which runs __eq__."""


class Node:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, o: object) -> bool:
        if self.n <= 0:
            return True
        return Node(self.n - 1) == Node(self.n - 1)


def main() -> None:
    print(Node(10000000) == Node(1))


if __name__ == "__main__":
    main()
