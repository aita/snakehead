"""Closures sharing the names a match statement's patterns bind (specification 6): each case's
capture is one variable of the function, which the closures read when they run, as in CPython."""
from collections.abc import Callable


def describe_all(xs: list[int | str]) -> None:
    fs: list[Callable[[], str]] = []
    for x in xs:
        match x:
            case int(n):
                fs.append(lambda: f"int {n}")
            case str(s):
                fs.append(lambda: "str " + s)
    for g in fs:
        print(g())


def main() -> None:
    describe_all([1, "a", 2, "b"])


if __name__ == "__main__":
    main()
