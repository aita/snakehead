"""Type aliases (implicit and TypeAlias) and typing's Optional and Union."""
from typing import Literal, Optional, TypeAlias, Union


class Ship:
    def __init__(self, name: str) -> None:
        self.name = name


class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item


Vec = tuple[float, float]
Path = list[Vec]
Grid = dict[tuple[int, int], int]
Target = Ship
MaybeShip = Ship | None
Score: TypeAlias = Union[int, str]
Boxes = list[Box[int]]
Mode = Literal["idle", "run"]
Named: TypeAlias = "dict[str, Ship]"
Other = Target | None
Count = int
Tally = Count


def add(a: Vec, b: Vec) -> Vec:
    return (a[0] + b[0], a[1] + b[1])


def length(path: Path) -> float:
    total = 0.0
    for p in path:
        total += abs(p[0]) + abs(p[1])
    return total


def first(ships: list[Target]) -> Optional[Ship]:
    if len(ships) == 0:
        return None
    return ships[0]


def describe(s: MaybeShip) -> str:
    if s is None:
        return "nobody"
    return s.name


def show(x: Score) -> str:
    if isinstance(x, int):
        return "int " + str(x)
    return "str " + x


def mode_name(m: Mode) -> str:
    return m


def main() -> None:
    print(add((1.0, 2.0), (0.5, 0.25)))
    print(length([(1.0, -1.0), (2.0, 0.5)]))
    g: Grid = {(0, 0): 1}
    g[(1, 2)] = 3
    print(g[(1, 2)], len(g))
    print(describe(first([Ship("a"), Ship("b")])), describe(first([])))
    print(show(3), show("x"))
    bs: Boxes = [Box(1), Box(2)]
    print(sum(b.item for b in bs))
    names: Named = {"s": Ship("s")}
    print(names["s"].name, mode_name("run"))
    o: Optional[int] = None
    u: Union[int, None] = 4
    print(o, u)
    w: Other = None
    k: Tally = 3
    print(w is None, k + 1, describe(first([Ship("z")])))


if __name__ == "__main__":
    main()
