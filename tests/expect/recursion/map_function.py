# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through the function of a map() iterator."""


def down(n: int) -> int:
    if n <= 0:
        return 0
    for v in map(down, [n - 1]):
        return v + 1
    return 0


def main() -> None:
    print(down(10000000))


if __name__ == "__main__":
    main()
