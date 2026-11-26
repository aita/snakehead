# error: 6:5: narrowed before calling its method upper
from typing import Any


def f(x: Any) -> None:
    x.upper()


def main() -> None:
    f('a')


if __name__ == "__main__":
    main()
