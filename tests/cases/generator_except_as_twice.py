"""Two `except ... as e` clauses of different exception classes in one generator: its locals are
struct fields, which must not be two fields of one name."""

from collections.abc import Iterator


def g() -> Iterator[int]:
    yield 0
    try:
        raise ValueError("a")
    except ValueError as e:
        print("v", e)
    try:
        raise TypeError("b")
    except TypeError as e:
        print("t", e)


def main() -> None:
    for v in g():
        print(v)


if __name__ == "__main__":
    main()
