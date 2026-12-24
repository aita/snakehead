# d.pop(key, None) and d.get(key, None): the value, or None where the key is missing.
from collections import Counter, OrderedDict, defaultdict
from enum import Enum

from snakehead.types import u64


class Colour(Enum):
    RED = 1


class Box:
    def __init__(self, n: int) -> None:
        self.n = n


class Key:
    def __init__(self, n: int) -> None:
        self.n = n

    def __hash__(self) -> int:
        if self.n < 0:
            raise ValueError("no hash")
        return self.n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Key) and other.n == self.n


def missing() -> str:
    print("the key")
    return "zz"


def values() -> None:
    ints = {"a": 1, "b": 0, "c": 1 << 80}
    n = ints.pop("a", None)
    if n is not None:
        print(n + 1)
    print(ints.pop("a", None), ints.pop("b", None), ints.pop("c", None), ints.pop(missing(), None), ints)
    print(ints.get("a", None), {"a": 0}.get("a", None))
    floats = {1: 0.0}
    print(floats.pop(1, None), floats.pop(1, None))
    bools = {1: False}
    print(bools.pop(1, None), bools.pop(1, None))
    strs = {(1, "x"): ""}
    print(repr(strs.pop((1, "x"), None)), strs.pop((1, "x"), None))
    lists = {1: [1, 2], 2: []}
    xs = lists.pop(1, None)
    if xs is not None:
        xs.append(3)
    print(xs, lists.pop(2, None), lists.pop(2, None), lists)
    pairs = {1.5: (1, "a")}
    print(pairs.pop(1.5, None), pairs.pop(1.5, None))
    colours = {"r": Colour.RED}
    print(colours.pop("r", None), colours.pop("r", None))
    sets = {"s": {1}}
    print(sets.pop("s", None), sets.pop("s", None))


def objects() -> None:
    boxes = {"a": Box(1)}
    a = boxes.pop("a", None)
    print(a.n if a is not None else None, boxes.pop("a", None) is None, len(boxes))


def with_none() -> None:
    # the values may be None themselves: the default is one of them
    d: dict[str, int | None] = {"a": None, "b": 2}
    print(d.pop("a", None), d.pop("b", None), d.pop("c", None), d.get("a", None), d)
    boxes: dict[str, Box | None] = {"a": None}
    print(boxes.pop("a", None) is None, len(boxes))


def defaults() -> None:
    # a default of the values' own type, as before
    d = {"a": 1}
    print(d.pop("b", 5), d.pop("a", 5), d.pop("a", 6))


def keys() -> None:
    d = {Key(1): 1, Key(2): 2}
    print(d.pop(Key(1), None), d.pop(Key(1), None), len(d))
    try:
        print(d.pop(Key(-1), None))
    except ValueError as e:
        print("ValueError", e)
    print(len(d))
    q = {1: 2, 3: 4}
    print(q.get(u64(1)), q.get(u64(1), None), q.pop(u64(1), None), q.pop(u64(1), None), q)


def collections() -> None:
    dd: defaultdict[str, int] = defaultdict(int)
    dd["a"] += 1
    print(dd.pop("a", None), dd.pop("a", None), dd.get("a", None), len(dd))
    c = Counter("abca")
    print(c.pop("a", None), c.pop("z", None), c)
    od: OrderedDict[str, int] = OrderedDict()
    od["x"] = 1
    od["y"] = 2
    od["z"] = 3
    print(od.pop("y", None), od.pop("y", None), od.pop("y", 7), list(od), od.get("q", None))
    on: OrderedDict[str, int | None] = OrderedDict()
    on["x"] = None
    print(on.pop("x", None), on.pop("x", None), len(on))
    ob: OrderedDict[str, Box] = OrderedDict()
    ob["x"] = Box(3)
    b = ob.pop("x", None)
    print(b.n if b is not None else None, ob.pop("x", None) is None)


def main() -> None:
    values()
    objects()
    with_none()
    defaults()
    keys()
    collections()


main()
