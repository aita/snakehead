# error: 6:12: `is` between two Any values is not supported
from typing import Any


def f(x: Any, y: Any) -> bool:
    return x is y


def main() -> None:
    print(f(1, 2))


if __name__ == "__main__":
    main()
