# expect: ValueError: int() base must be >= 2 and <= 36, or 0
# expect-line: 14
# expect-cpython: ValueError
"""A constant int() base out of range raises ValueError when it runs, as CPython's does, and is
warned of when compiling: it was a compile-time error."""


def main() -> None:
    try:
        print(int("10", 1))
    except ValueError as e:
        print("caught", e)
    print("next")
    print(int("10", 37))


if __name__ == "__main__":
    main()
