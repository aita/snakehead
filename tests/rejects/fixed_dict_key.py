# error: 6:18: dict keys must be int, float, str, bool, an Enum, a tuple of those, a frozenset, an object of a class with __hash__, or a union of int, str, bool, None and plain Enums yet
from snakehead import i32


def main() -> None:
    counts: dict[i32, int] = {}
    print(counts)
