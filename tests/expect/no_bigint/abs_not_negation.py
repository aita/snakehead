# expect: IndexError: list index out of range
# expect-line: 9
"""abs(a) is not the value -a, wrapped or not, for an a above 0: a test of `-a + 4` proves nothing of
`abs(a) + 4` (docs/design/relations.md). The index keeps its check, as CPython's does."""


def f(a: int, xs: list[int]) -> int:
    if 0 <= -a + 4 < len(xs):
        return xs[abs(a) + 4]
    return -1


def main() -> None:
    print(f(3, [1, 2, 3, 4, 5]))


if __name__ == "__main__":
    main()
