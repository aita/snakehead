# error: 6:9: an Any value must be narrowed before arithmetic
from typing import Any


def f(x: Any) -> None:
    y = x + 1
    del y


def main() -> None:
    f(1)


if __name__ == "__main__":
    main()
