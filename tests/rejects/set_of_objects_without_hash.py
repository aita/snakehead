# error: 8:15: set elements must be int, float, str, bool, an Enum, a fixed-width number, a tuple of those, a frozenset, an object of a class with __hash__, or a union of int, str, bool, None, plain Enums and frozen dataclasses yet
class Point:
    def __init__(self, x: int) -> None:
        self.x = x


def main() -> None:
    seen: set[Point] = set()
    print(len(seen))


if __name__ == "__main__":
    main()
