"""collections.OrderedDict from snakehead's standard modules, against CPython's."""

from collections import OrderedDict


def show(o: OrderedDict[str, int]) -> None:
    print(o, len(o), list(o), list(reversed(o)))
    print(o.keys(), o.values(), o.items())


def attempt(how: int) -> None:
    o = OrderedDict([("a", 1), ("b", 2), ("c", 3)])
    try:
        for k in o:
            print(k, end=" ")
            if how == 0:
                o[k + "x"] = 1
            elif how == 1:
                o.move_to_end(k)
            elif how == 2:
                del o[k]
            elif how == 3:
                o[k] = 10
            elif how == 4:
                o.move_to_end("c")
            elif how == 5:
                o.clear()
        print("done", o)
    except RuntimeError as e:
        print("RuntimeError", e)


class LRU:
    def __init__(self, size: int) -> None:
        self.size = size
        self.items: OrderedDict[int, str] = OrderedDict()

    def get(self, k: int) -> str:
        if k in self.items:
            self.items.move_to_end(k)
            return self.items[k]
        v = f"v{k}"
        self.items[k] = v
        if len(self.items) > self.size:
            self.items.popitem(last=False)
        return v


def main() -> None:
    o = OrderedDict([("a", 1), ("b", 2), ("c", 3)])
    show(o)
    o.move_to_end("a")
    o.move_to_end("c", last=False)
    show(o)
    o["d"] = 4
    o["b"] = 20
    o["b"] += 1
    del o["c"]
    show(o)
    print(o.popitem(), o.popitem(last=False), o)
    show(o)
    o.update([("x", 1), ("a", 2)])
    o.update({"y": 5})
    show(o)
    print(o.pop("x"), o.pop("zz", -1), o.get("y"), o.get("zz"), o.get("zz", 3), o.setdefault("y", 9), o.setdefault("w", 9))
    show(o)
    c = o.copy()
    print(c == o, c != o, c is o)
    c.move_to_end("a")
    print(c == o, c == {"a": 2, "y": 5, "w": 9}, dict(c), dict(c) == dict(o))
    c.clear()
    show(c)
    for k, v in o.items():
        print(k, v)
    for v in o.values():
        print(v, end=" ")
    print("a" in o, "a" in o.keys(), 5 in o.values(), sorted(o.items()), bool(o), bool(c))
    print(OrderedDict(b=1, a=2), OrderedDict({"q": 1}), OrderedDict(o))
    for f in range(6):
        attempt(f)
    try:
        c.popitem()
    except KeyError as e:
        print("KeyError", e)
    try:
        c.move_to_end("no")
    except KeyError as e:
        print("KeyError", e)
    try:
        c.pop("no")
    except KeyError as e:
        print("KeyError", e)
    try:
        print(c["no"])
    except KeyError as e:
        print("KeyError", e)
    try:
        del c["no"]
    except KeyError as e:
        print("KeyError", e)
    it = iter(o.items())
    o["late"] = 0
    try:
        next(it)
    except RuntimeError as e2:
        print("RuntimeError", e2)
    lru = LRU(3)
    for k2 in [1, 2, 3, 1, 4, 5, 1, 2]:
        lru.get(k2)
    print(lru.items)


main()
