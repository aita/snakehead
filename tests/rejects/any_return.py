# error: 6:12: an Any value where str is expected
from typing import Any


def f(x: Any) -> str:
    return x


def main() -> None:
    print(f(1))


if __name__ == "__main__":
    main()
