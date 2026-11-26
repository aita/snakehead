# error: 6:14: cannot be stored as Any yet
from typing import Any


def f() -> None:
    x: Any = (1, 2)
    del x


def main() -> None:
    f()


if __name__ == "__main__":
    main()
