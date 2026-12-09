# expect: ZeroDivisionError: division by zero
# expect-line: 11
# expect-cpython: ZeroDivisionError
"""A default value that always raises raises once, where the def runs, as CPython
evaluates a default once at def time; before, the program ran on and every call that left the
argument out raised."""

print("top")


def g(x: int = 1 // 0) -> int:
    return x


def main() -> None:
    print("never")


if __name__ == "__main__":
    main()
