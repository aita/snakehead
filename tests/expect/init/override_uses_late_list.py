# expect: AttributeError: 'Derived' object has no attribute 'items'
# expect-line: 23
# expect-cpython: AttributeError
"""follow-up (B1): an override called from the base's __init__ appends to a list field the
subclass assigns after super().__init__(): CPython's AttributeError, not a call on a null list."""


class Base:
    def __init__(self) -> None:
        self.size = 0
        self.size = self.measure()

    def measure(self) -> int:
        return 1


class Derived(Base):
    def __init__(self) -> None:
        super().__init__()
        self.items: list[int] = [1, 2]

    def measure(self) -> int:
        self.items.append(5)
        return len(self.items)


def main() -> None:
    print(Base().size)
    print(Derived().size)


if __name__ == "__main__":
    main()
