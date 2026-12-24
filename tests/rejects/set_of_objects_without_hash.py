# error: 11:15: set elements must be int, float, str, bool, an Enum, a fixed-width number, a tuple of those, a frozenset, an object by its __hash__ or its identity, or a union of int, str, bool, None, plain Enums and frozen dataclasses, or of classes that share a base's __eq__ yet
class Point:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, o: object) -> bool:
        return isinstance(o, Point) and o.x == self.x


def main() -> None:
    seen: set[Point] = set()
    print(len(seen))


if __name__ == "__main__":
    main()
