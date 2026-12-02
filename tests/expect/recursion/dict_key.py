# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through a dict key's __hash__, which building the dict literal runs."""


class Key:
    def __init__(self, n: int) -> None:
        self.n = n

    def __hash__(self) -> int:
        if self.n <= 0:
            return 0
        d: dict[Key, int] = {Key(self.n - 1): 1}
        return self.n if d else 0

    def __eq__(self, o: object) -> bool:
        return True


def main() -> None:
    print(hash(Key(10000000)))


if __name__ == "__main__":
    main()
