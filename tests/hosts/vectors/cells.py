"""What lists, tuples, dicts and sets make of a host class's eq() and hash() (vectors.hpp): `in`,
index(), remove() and == by __eq__, objects as keys and elements.

The VM refuses this program (tests/vm_test.py): its own containers do not ask a host's __eq__ yet.
"""
from vectors import Cell, Circle, Row, Shape, Vec, comparisons


def lists() -> None:
    a, b, c = Vec(1.0, 2.0), Vec(1.0, 2.0), Vec(9.0, 9.0)
    before = comparisons()
    path = [c, a]
    print(b in path, b not in path, Vec() in path, path.index(b), path.count(b))
    print(path == [c, b], [a] == [c], (a, 1) == (b, 1), comparisons() - before)
    path.remove(b)
    print(len(path))
    n = Vec(float("nan"), 0.0)
    print(n in [n], n == n)   # a list finds the same object before it asks __eq__
    row = Row()
    print(Cell(2, 4) in row, Cell(2, 5) in row, Cell(2, 4) not in row)


def keys() -> None:
    seen: dict[Cell, str] = {}
    for col in range(20):
        for row in range(20):
            seen[Cell(col, row)] = f"{col}:{row}"
    print(len(seen), seen[Cell(3, 4)], Cell(19, 19) in seen, Cell(20, 0) in seen, seen.get(Cell(0, 20), "none"))
    seen[Cell(3, 4)] = "again"
    print(len(seen), seen[Cell(3, 4)], seen.pop(Cell(3, 4)), len(seen))
    marks = {Cell(1, 1), Cell(1, 1), Cell(2, 1)}
    marks.add(Cell(2, 1))
    marks.discard(Cell(1, 1))
    print(len(marks), Cell(2, 1) in marks, {Cell(1, 2): 1} == {Cell(1, 2): 1}, {Cell(1, 2)} == {Cell(2, 1)})


def shapes() -> None:
    """Compared through the base class: its eq() and hash() are virtual."""
    a, b, plain = Circle(2.0), Circle(2.0), Shape(2.0)
    all_: list[Shape] = [plain, a]
    print(b in all_, Circle(3.0) in all_, all_.count(b), all_.index(b), all_ == [plain, b], all_ == [Shape(2.0), b])
    first: Shape = a
    print(first == b, first != b, plain == Shape(2.0), plain == plain)
    names: dict[Shape, str] = {a: "circle", plain: "shape"}
    print(names[b], names.get(Shape(2.0), "none"), len({a, b, plain}))


class Tile(Cell):
    """Its own methods called eq and hash are not the host's."""

    def __init__(self, col: int) -> None:
        super().__init__(col, 0)
        self.eq = 5

    def hash(self) -> str:
        return "no"


def tiles() -> None:
    a, b = Tile(1), Tile(1)
    print(a == b, a in [Tile(2), b], {a: 1}[b], a.eq, a.hash(), len({a, b, Tile(3)}))


def main() -> None:
    lists()
    shapes()
    tiles()
    keys()


if __name__ == "__main__":
    main()
