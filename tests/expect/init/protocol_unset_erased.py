# expect: AttributeError: 'Lazy' object has no attribute 'name'
# expect-line: 29
# expect-cpython: AttributeError
"""item 6, decision 6: a class whose construction may skip its base's __init__,
stored as a Protocol (an erased value). A read of the attribute through the Protocol where the
object has not set the field is CPython's AttributeError, at the read; where it has, it reads."""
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


def main() -> None:
    a: Named = Lazy(True)
    print(a.name)
    b: Named = Lazy(False)
    print(b.name)


if __name__ == "__main__":
    main()
