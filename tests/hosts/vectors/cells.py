"""What lists, tuples, dicts and sets make of a host class's eq() and hash() (vectors.hpp): `in`,
index(), remove() and == by __eq__, objects as keys and elements.

The VM refuses this program (tests/vm_test.py): its own containers do not ask a host's __eq__ yet.
"""
from vectors import Cell, Row, Vec, comparisons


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


def main() -> None:
    lists()
    keys()


if __name__ == "__main__":
    main()
