# error: 6:14: narrowed before iterating it
from typing import Any


def f(x: Any) -> None:
    for v in x:
        del v


def main() -> None:
    f(1)


if __name__ == "__main__":
    main()
