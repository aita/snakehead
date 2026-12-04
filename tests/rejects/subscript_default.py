# error: 4:16: a default value must be a constant: literals, names of constants, operators on them, or a tuple of them
"""A default that indexes a tuple: the error is about the default, not a module constant."""

def f(n: int = (1, 2)[0]) -> int:
    return n


def main() -> None:
    print(f())


if __name__ == "__main__":
    main()
