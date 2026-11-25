"""TypedDicts (typing.TypedDict, class syntax, total=, Required and NotRequired): structs
read and written with dict syntax, made from a dict literal where one is expected or from
keyword arguments; `"k" in d`, d.get(k), len(d), del d[k]; printed as CPython prints the
dict, its keys in the order they were added; == as dicts; shared, as a dict is. At the end a
key that is not required is read where it is missing (KeyError)."""
from typing import NotRequired, Required, TypedDict


class Movie(TypedDict):
    title: str
    year: NotRequired[int]


class Options(TypedDict, total=False):
    verbose: bool
    name: Required[str]
    level: int


class Shelf(TypedDict):
    label: str
    movies: list[Movie]


def describe(m: Movie) -> str:
    if "year" in m:
        return m["title"] + " (" + str(m["year"]) + ")"
    return m["title"]


def make(title: str) -> Movie:
    return {"title": title}


def main() -> None:
    m: Movie = {"title": "Alien", "year": 1979}
    print(m, describe(m), len(m))
    n = make("Heat")
    print(n, describe(n), "year" in n, "year" not in n, n.get("year"), n.get("year", 0))
    n["year"] = 1995
    print(n, n.get("year"), n["year"] + 1)
    del n["year"]
    print(n, len(n))
    late: Movie = {"year": 2001, "title": "Late"}
    print(late, late == {"title": "Late", "year": 2001}, late == m)
    alias = late
    alias["title"] = "Later"
    print(late["title"], late.get("title"))
    o = Options(name="run", level=2)
    print(o, "verbose" in o)
    o["verbose"] = True
    print(o)
    shelf: Shelf = {"label": "sci-fi", "movies": [m, {"title": "Dune"}]}
    shelf["movies"].append(make("Moon"))
    print(shelf, len(shelf["movies"]))
    print(n["year"])


if __name__ == "__main__":
    main()
