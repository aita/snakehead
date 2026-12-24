"""f(a, *xs, g(xs)): the items of a list spread into *args are taken before the arguments after it run,
as CPython takes them, whatever those do to the list; but f(*xs, k=g(xs)), the list the only
positional argument, takes them after the keywords. A list no later argument changes is read as it is
(the C++ of plain_calls has no copy)."""


def grow(xs: list[str], x: str) -> str:
    xs.append(x)
    return "g" + x


def quiet(x: str) -> str:
    return x + "."


def join(*a: str) -> str:
    return ",".join(list(a))


def ended(first: str, *a: str, end: str = "") -> str:
    return first + ":" + ",".join(list(a)) + end


def only(*a: str, start: str = "", end: str = "") -> str:
    return start + ",".join(list(a)) + end


def total(*a: int) -> int:
    return sum(a)


def pop(xs: list[int]) -> int:
    return xs.pop()


class Row:
    def __init__(self, *cells: str, last: str = "") -> None:
        self.cells = list(cells) + [last]

    def with_(self, *more: str) -> str:
        return join(*self.cells, *more)


class Wide(Row):
    def __init__(self, names: list[str]) -> None:
        super().__init__(*names, last=grow(names, "s"))


def plain_calls(names: list[str]) -> None:
    print(
        join(*names),
        join(*names, "x"),
        join(*names, quiet("y")),
        ended("e", *names, end="!"),
    )


def renew(row: Row, x: str) -> str:
    """Changes the list of the row, then gives the row another."""
    row.cells.append(x)
    row.cells = ["new"]
    return x


def keywords(names: list[str]) -> None:
    print(only(*names, end=grow(names, "p")), names)
    row = Row("a", "b")
    print(only(*row.cells, end=renew(row, "q")), row.cells)
    print(only(*row.cells, start=renew(row, "r"), end=renew(row, "s")), row.cells)
    print(ended(*["x"], *names, end=grow(names, "t")))


def main() -> None:
    names = ["up", "down"]
    plain_calls(names)
    print(join(*names, grow(names, "a")), names)
    print(ended("e", *names, end=grow(names, "b")), names)
    print(ended(grow(names, "c"), *names), names)  # evaluated before the list is spread
    print(join("h", *names, *names, grow(names, "d"), *names))
    print(join(*names, *[grow(names, k) for k in "ef"]))
    print(join(*names, join(*names, grow(names, "i"))), len(names))
    ns = [1, 2, 3, 2**70]
    print(total(*ns, pop(ns)), total(*ns, -pop(ns), *ns), ns)
    row = Row(*names[:2], last=grow(names, "j"))
    print(row.with_(*names, grow(row.cells, "k")), row.cells)
    print(Row(*names, last=grow(names, "l")).cells == names)
    print(Wide(names).cells[-2:], names[-1])
    keywords(names[:2])
    for i in range(3):
        if len(join(*names, grow(names, str(i)))) > 40:
            print(i, join(*names, grow(names, "m")).count("m"))


main()
