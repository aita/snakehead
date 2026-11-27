# expect: ValueError: n must be non-negative, got -4
# expect-line: 11
# expect-cpython: ValueError
"""A user program raising a built-in exception that is a fault (decision 2): the program
stops with CPython's type and message, at the line of the raise. The finally clause on the way
out runs, as CPython runs it."""


def double(n: int) -> int:
    if n < 0:
        raise ValueError(f"n must be non-negative, got {n}")
    return n * 2


def main() -> None:
    print(double(3))
    try:
        print(double(-4))
    finally:
        print("cleanup")


if __name__ == "__main__":
    main()
