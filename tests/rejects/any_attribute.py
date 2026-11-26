# error: 8:12: narrowed before reading its attribute name
from typing import Any


def f(x: Any) -> str:
    if isinstance(x, int):
        return 'int'
    return x.name


def main() -> None:
    print(f(1))


if __name__ == "__main__":
    main()
