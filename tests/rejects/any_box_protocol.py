# error: 15:14: Named where Any is expected: Named is a Protocol
from typing import Any, Protocol


class Named(Protocol):
    name: str


class Dog:
    def __init__(self) -> None:
        self.name = "rex"


def keep(n: Named) -> Any:
    x: Any = n
    return x


def main() -> None:
    d: Named = Dog()
    print(keep(d) is None)


if __name__ == "__main__":
    main()
