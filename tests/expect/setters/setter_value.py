# expect: ValueError: zoom must be positive, got -1.000000
# expect-line: 12
"""A host property's setter that refuses its value (the host reports a ValueError, SPEC.md 5.2
B4): the exception is raised at the line of the assignment, as CPython's property setter raises
it, and the property keeps its value."""
from shapes import Point


def main() -> None:
    p = Point()
    p.zoom = 2.0
    p.zoom = p.zoom - 3.0
    print("not reached")


if __name__ == "__main__":
    main()
