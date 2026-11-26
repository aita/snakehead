# error: 6:17: an Any value must be narrowed before type() of it
from typing import Any


def f(x: Any) -> str:
    return type(x).__name__


def main() -> None:
    print(f(1))


if __name__ == "__main__":
    main()
