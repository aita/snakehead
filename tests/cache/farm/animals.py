"""A base class the other modules use; tests/cache_test.py edits it."""


class Animal:
    def __init__(self, name: str) -> None:
        self.name = name

    def speak(self) -> str:
        return self.name + " says hello"

    def legs(self) -> int:
        return 4


def count_legs(xs: list[Animal]) -> int:
    total = 0
    for x in xs:
        total += x.legs()
    return total
