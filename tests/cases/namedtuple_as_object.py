"""A NamedTuple held as an object is a tuple there: isinstance(), its items, its length, a loop."""
from typing import NamedTuple


class P(NamedTuple):
    x: int
    y: str


class V(NamedTuple):
    a: int
    b: str


class One(NamedTuple):
    only: str


class Deep(NamedTuple):
    p: P
    t: tuple[int, int]
    q: P | None


class Plain:
    pass


def n(o: object) -> str:
    if isinstance(o, tuple):
        if len(o) == 0:
            return "empty"
        first = o[0]
        kinds = ["int" if isinstance(x, int) else "P" if isinstance(x, P) else "tuple" if isinstance(x, tuple) else "other" for x in o]
        return f"{len(o)} {kinds} {first if isinstance(first, int) else -1}"
    return "no tuple"


class Listed(NamedTuple):
    xs: list[int]
    k: int


def main() -> None:
    p = P(1, "a")
    for o in [n(p), n((1, 2, 3)), n(V(2, "v")), n(One("o")), n(Deep(p, (1, 2), None)), n(Deep(p, (1, 2), p)), n([1]), n(Plain()), n(())]:
        print(o)
    held: object = p
    if isinstance(held, P):
        print(held.x, held is p)
    held = Listed([1], 2)
    print(isinstance(held, tuple), isinstance(held, list))


def first(o: object) -> str:
    match o:
        case tuple():
            return "tuple"
        case _:
            return "no"


main()
print(first(P(1, "b")), first((1,)), first([1]))
