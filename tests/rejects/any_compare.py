# error: 6:12: narrowed before comparing it
from typing import Any


def f(x: Any) -> bool:
    return x == 1


def main() -> None:
    print(f(1))


if __name__ == "__main__":
    main()
