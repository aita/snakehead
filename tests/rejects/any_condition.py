# error: 6:8: narrowed before using it as a condition
from typing import Any


def f(x: Any) -> int:
    if x:
        return 1
    return 0


def main() -> None:
    print(f(1))


if __name__ == "__main__":
    main()
