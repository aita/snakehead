# error: 5:10: a union with Any is not supported
from typing import Any


def f(x: int | str | Any) -> None:
    pass


def main() -> None:
    f(1)


if __name__ == "__main__":
    main()
