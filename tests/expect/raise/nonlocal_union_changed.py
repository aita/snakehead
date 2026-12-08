# expect: TypeError: expected int, got str
"""SPEC.md 4.3 row 10 for a local in a cell: narrowed by isinstance(), then changed by a nested
function through `nonlocal` (Python's typing does not see the call): read again with a check, a
TypeError where CPython would go on with the str."""


def main() -> None:
    u: int | str = 3

    def change() -> None:
        nonlocal u
        u = "three"

    if isinstance(u, int):
        change()
        print(u + 1)


if __name__ == "__main__":
    main()
