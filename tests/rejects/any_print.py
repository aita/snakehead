# error: 6:11: narrowed before printing it
from typing import Any


def f(x: Any) -> None:
    print(x)


def main() -> None:
    f(1)


if __name__ == "__main__":
    main()
