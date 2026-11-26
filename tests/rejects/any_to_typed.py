# error: 6:14: an Any value where int is expected: narrow it first
from typing import Any


def f(x: Any) -> None:
    n: int = x
    del n


def main() -> None:
    f(1)


if __name__ == "__main__":
    main()
