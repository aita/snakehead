# error: 4:16: a default value must be a constant: literals, names of constants, operators on them, or a tuple of them
"""A call as a default: CPython runs it when the def runs."""

def f(n: int = abs(-1)) -> int:
    return n


def main() -> None:
    print(f())


if __name__ == "__main__":
    main()
