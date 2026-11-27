# expect: AttributeError: 'Lazy' object has no attribute 'name'
# expect-line: 26
# expect-cpython: AttributeError
"""item 6, decision 6: a class whose construction may skip its base's __init__,
passed to a function's Protocol parameter (a template of the class). A read of the attribute
where the object has not set the field is CPython's AttributeError, at the read in the function."""
from typing import Protocol


class Named(Protocol):
    name: str


class Base:
    def __init__(self, name: str) -> None:
        self.name = name


class Lazy(Base):
    def __init__(self, ready: bool) -> None:
        if ready:
            super().__init__("lazy")


def show(n: Named) -> None:
    print(n.name)


def main() -> None:
    show(Lazy(True))
    show(Lazy(False))


if __name__ == "__main__":
    main()
