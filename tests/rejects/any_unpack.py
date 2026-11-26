# error: 6:12: narrowed before unpacking it
from typing import Any


def f(x: Any) -> None:
    a, b = x
    del a, b


def main() -> None:
    f(1)


if __name__ == "__main__":
    main()
