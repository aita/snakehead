# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through a key function the runtime calls (sorted(key=...))."""


def key(n: int) -> int:
    if n <= 0:
        return 0
    return sorted([n - 1], key=key)[0]


def main() -> None:
    print(key(10000000))


if __name__ == "__main__":
    main()
