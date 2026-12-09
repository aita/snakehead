# error: 6:12: `is` between an Any and int is not supported
from typing import Any


def f(x: Any, n: int) -> bool:
    return x is n


def main() -> None:
    print(f(1, 1))


if __name__ == "__main__":
    main()
