# error: 15:12: except AttributeError: this is a fault, which cannot be caught; an attribute missing where it is read
"""except AttributeError around a computed getattr() is rejected, as except KeyError is
(SPEC.md 4.1): a missing attribute is a fault; test hasattr() or give getattr() a default."""
from typing import Any


class A:
    def __init__(self) -> None:
        self.n = 1


def f(a: A, name: str) -> None:
    try:
        v: Any = getattr(a, name)
    except AttributeError:
        v = None
    print(v is None)


def main() -> None:
    f(A(), "n")


if __name__ == "__main__":
    main()
