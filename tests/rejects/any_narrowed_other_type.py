# error: 7:16: expected str, got int
from typing import Any


def f(x: Any) -> str:
    if isinstance(x, int):
        return x
    return ''


def main() -> None:
    print(f(1))


if __name__ == "__main__":
    main()
