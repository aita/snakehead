# error: 6:5: narrowed before calling it
from typing import Any


def f(g: Any) -> None:
    g()


def main() -> None:
    f(1)


if __name__ == "__main__":
    main()
