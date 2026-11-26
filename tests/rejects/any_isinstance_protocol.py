# error: 15:22: isinstance() with a Protocol is not supported
from typing import Any, Protocol


class Named(Protocol):
    name: str


class Dog:
    def __init__(self) -> None:
        self.name = "rex"


def f(x: Any) -> str:
    if isinstance(x, Named):
        return "named"
    return "-"


def main() -> None:
    print(f(Dog()))


if __name__ == "__main__":
    main()
