# error: 6:26: isinstance() of an Any takes int, float, bool, str, bytes, bytearray, list, dict or a class
from typing import Any


def f(x: Any) -> bool:
    return isinstance(x, tuple)


def main() -> None:
    print(f(1))


if __name__ == "__main__":
    main()
