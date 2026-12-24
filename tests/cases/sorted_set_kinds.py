# sorted() of a set, of each kind of element that has an order here.
from typing import Literal

from snakehead.types import u8


def main() -> None:
    a: set[Literal["x", "y"]] = {"y", "x"}
    b: set[tuple[int, tuple[str, float]]] = {(2, ("a", 1.0)), (1, ("b", 2.0)), (1, ("a", 0.5))}
    c = {u8(4), u8(2)}
    d = {True, False}
    e: set[tuple[int, ...]] = {(3, 1), (3,), (1, 5)}
    print(sorted(a), sorted(b), sorted(c), sorted(d))
    print(sorted(e))


main()
