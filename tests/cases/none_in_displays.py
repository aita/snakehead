"""None written among a display's items, or among the items of its tuples, makes them T | None, as mypy
joins them, where nothing says the type."""


class Shape:
    def __init__(self, n: int) -> None:
        self.n = n


class Square(Shape):
    pass


class Circle(Shape):
    pass


def area(s: Shape | None) -> int:
    return 0 if s is None else s.n * s.n


def main() -> None:
    for name, height in [("ann", 1.5), ("bob", None), ("eve", 2.25)]:
        print(name, -1.0 if height is None else height * 2)
    xs = [None, 3, None, 4]
    print(xs, sum([x for x in xs if x is not None]))
    words = ["a", None]
    words.append("b")
    words.append(None)
    print(words)
    rows = [("x", 1, None), ("y", None, "s"), ("z", 3, "t")]
    rows.append(("w", None, None))
    print(rows, [b for _, a, b in rows if a is None])
    d = {"a": (1, None), "b": (2, "z")}
    d["c"] = (3, None)
    print(d, {"k": None, "l": 2.5})
    nested = [("p", (1, None)), ("q", (None, b"2"))]
    print(nested)
    gaps = [("m", 1), None, ("n", None)]
    print(gaps, len([g for g in gaps if g is None]))
    shapes = [("s", Square(2)), ("none", None), ("c", Circle(3))]
    print([(name, area(s)) for name, s in shapes])
    lists = [("e", [1, 2]), ("f", None)]
    print(lists)


main()
