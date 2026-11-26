# error: 19:12: an Any value where Named is expected: an Any cannot become a Protocol
from typing import Any, Protocol


class Named(Protocol):
    name: str


class Dog:
    def __init__(self) -> None:
        self.name = "rex"


def show(n: Named) -> str:
    return n.name


def f(x: Any) -> str:
    return show(x)


def main() -> None:
    print(f(Dog()))


if __name__ == "__main__":
    main()
