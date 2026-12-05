# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""`x in set()` hashes x first, as CPython does (item 5): a recursive __hash__ raises."""


class Key:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Key) and other.n == self.n

    def __hash__(self) -> int:
        if self.n <= 0:
            return 0
        return hash(Key(self.n - 1)) + 1


def main() -> None:
    s: set[Key] = set()
    print(Key(10000000) in s)


if __name__ == "__main__":
    main()
