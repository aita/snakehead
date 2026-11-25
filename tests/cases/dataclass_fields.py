"""Dataclass fields: dataclasses.field() with default, default_factory (a new value for each
object), init, repr, compare and kw_only; @dataclass(kw_only=True) and KW_ONLY; InitVar
passed to __post_init__; ClassVar constants; replace(), astuple() and asdict()."""
from dataclasses import KW_ONLY, InitVar, asdict, astuple, dataclass, field, replace
from enum import Enum
from typing import ClassVar


class Kind(Enum):
    TOOL = 1
    FOOD = 2


@dataclass
class Item:
    name: str
    kind: Kind = Kind.TOOL
    weight: float = field(default=1.0, repr=False)


def starter_items() -> list[Item]:
    print("starter_items runs")
    return [Item("knife"), Item("bread", Kind.FOOD, 0.5)]


@dataclass
class Inventory:
    owner: str
    items: list[Item] = field(default_factory=list)
    tags: set[str] = field(default_factory=set, repr=False)   # a set does not print yet
    counts: dict[str, int] = field(default_factory=dict)
    starters: list[Item] = field(default_factory=starter_items)
    slots: list[int] = field(default_factory=lambda: [0, 0, 0])
    # outside __init__: the constructor makes it, and == does not compare it
    log: list[str] = field(default_factory=list, init=False, compare=False)
    version: int = field(default=1, init=False)

    LIMIT: ClassVar[int] = 3

    def add(self, item: Item) -> bool:
        if len(self.items) >= Inventory.LIMIT:
            self.log.append("full: " + item.name)
            return False
        self.items.append(item)
        self.log.append("added " + item.name)
        self.version += 1
        return True


@dataclass(kw_only=True)
class Options:
    width: int = 80
    height: int = 24
    title: str


@dataclass
class Window:
    name: str
    _: KW_ONLY
    x: int = 0
    y: int = 0
    visible: bool = True


@dataclass
class Account:
    owner: str
    cents: int
    secret: str = field(default="", repr=False, compare=False)
    rate: InitVar[float] = 0.0
    bonus: InitVar[int] = 0

    def __post_init__(self, rate: float, bonus: int) -> None:
        self.cents = self.cents + int(self.cents * rate) + bonus


@dataclass
class Size:
    w: int
    h: int
    unit: str = "px"
    SCALE: ClassVar[float] = 2.0

    def scaled(self) -> float:
        return self.w * self.SCALE


@dataclass(frozen=True)
class Point:
    x: int
    y: int
    label: int = field(default=0, compare=False)


@dataclass
class Rgb:
    r: int
    g: int
    b: int


@dataclass(frozen=True)
class Seg:
    a: Point
    b: Point


def main() -> None:
    a = Inventory("ann")
    b = Inventory("bob")
    a.add(Item("rope"))
    a.items[0].weight = 2.5
    a.slots[0] = 5
    a.tags.add("red")
    a.counts["rope"] = 1
    # each object has lists, sets and dicts of its own
    print(a.items, b.items, a.slots, b.slots, sorted(a.tags), sorted(b.tags), a.counts, b.counts)
    for name in ["axe", "saw", "pin"]:
        a.add(Item(name))
    print(len(a.items), a.log, a.version, b.version)
    print(a)
    print(a == Inventory("ann", a.items, a.tags, {}, a.starters, [0, 0, 0]))
    c = Inventory("cy", [Item("cup", Kind.FOOD)], {"blue"}, {"x": 1})
    print(c.owner, c.items, sorted(c.tags), c.counts, len(c.starters), c.slots)
    print(Inventory.LIMIT, c.LIMIT)

    o = Options(title="main")
    print(o, Options(height=10, title="t", width=5))
    w = Window("w", x=3, visible=False)
    print(w, Window("v", y=7))

    acc = Account("ann", 1000, "pw", 0.5, 7)
    print(acc, acc.cents)
    print(Account("bob", 200), Account("bob", 200, bonus=1))
    print(acc == Account("ann", 1507, "other"))

    s = Size(3, 4)
    print(s.scaled(), Size.SCALE, s)
    t = replace(s, h=10)
    print(t, s, replace(t, unit="em", w=1))
    acc2 = replace(acc, cents=5, bonus=2)
    print(acc2, acc2.secret)

    p = Point(1, 2, 9)
    q = replace(p, y=5)
    print(p, q, p == Point(1, 2), astuple(p), astuple(q))
    seg = Seg(p, q)
    print(astuple(seg), astuple(s), astuple(w))
    rgb = Rgb(10, 20, 30)
    d = asdict(rgb)
    d["g"] = 0
    print(d, rgb, asdict(rgb))


if __name__ == "__main__":
    main()
