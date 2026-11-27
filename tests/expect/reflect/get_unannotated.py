# expect: TypeError: 'x' of 'Point' has no class-body annotation
# expect-line: 15
# expect-cpython: TypeError
"""M5, section 6: reflect.get() of a field without a class-body annotation: neither side
knows its type, so both stop (P3: snakehead.reflect raises the TypeError compiled code faults with)."""
from snakehead import reflect


class Point:
    def __init__(self) -> None:
        self.x = 1


def main() -> None:
    print(reflect.get(Point(), "x", int))


if __name__ == "__main__":
    main()
