# snakehead: mode=python
"""Lists of tuples and unions with one, read by dynamic code from typed fields and functions."""


class Box:
    def __init__(self) -> None:
        self.pairs: list[tuple[int, float]] = [(1, 1.5), (2, 2.5)]
        self.runs: list[tuple[int, ...]] = [(1, 2), (3,)]
        self.nested: list[list[tuple[int, str]]] = [[(1, "a")]]
        self.maybe: list[tuple[int, str]] | None = [(4, "d")]
        self.by_name: dict[str, list[int]] = {"x": [1, 2]}
        self.sets: list[set[int]] = [{1}]

    def found(self) -> list[tuple[int, str]] | None:
        return self.maybe


def rows() -> list[tuple[int, bool]]:
    return [(1, True), (2, False)]


def show(b, f):
    print(b.pairs, b.runs, b.nested, b.maybe, b.by_name, b.sets)
    for n, x in b.pairs:
        print(n + 1, x * 2)
    print(b.found(), b.found()[0][0] + 1, b.runs[1] + (9,))
    print(f(), f()[0][1])


show(Box(), rows)
