# error: 6:20: an Any value must be narrowed before hasattr() of it
from typing import Any


def f(x: Any) -> bool:
    return hasattr(x, "name")


def main() -> None:
    print(f(1))


if __name__ == "__main__":
    main()
