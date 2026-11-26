# error: 11:7: only a list[Any] can be stored as Any
from typing import Any


def f(x: Any) -> None:
    pass


def g() -> None:
    ys = [1, 2]
    f(ys)


def main() -> None:
    g()


if __name__ == "__main__":
    main()
