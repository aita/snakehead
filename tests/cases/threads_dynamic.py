"""T7 for values whose type is known at run time: Any fields and items, and fields read and written
by name, raced for by several threads."""
from threading import Thread
from typing import Any


class Box:
    def __init__(self) -> None:
        self.value: Any = 0
        self.items: list[Any] = [0, 1, 2, "one"]
        self.table: dict[str, Any] = {}
        self.name = "n0"


def whole(v: Any) -> bool:
    """What one of the writers stored, not a mixture of two."""
    if v is None:
        return True
    if isinstance(v, str):
        return v in ("one", "two")
    if isinstance(v, list):
        a, b = v[0], v[1]
        return len(v) == 2 and isinstance(a, int) and isinstance(b, int) and a == b
    return isinstance(v, int) and v in (0, 1, 2)


def write(b: Box, who: int) -> None:
    for i in range(1500):
        v: Any = who if i % 3 == 0 else [who, who] if i % 3 == 1 else ("one" if who == 1 else "two")
        b.value = v
        b.items[i % 4] = v
        b.table[f"k{i % 10}"] = v
        setattr(b, "name", f"n{who}")


def read(b: Box, bad: list[str]) -> None:
    for i in range(1500):
        if not whole(b.value):
            bad.append("value")
        if not whole(b.items[i % 4]):
            bad.append("items")
        if not whole(b.table.get(f"k{i % 10}", 0)):
            bad.append("table")
        name = getattr(b, "name")
        if not (isinstance(name, str) and name in ("n0", "n1", "n2")):
            bad.append("name")


def main() -> None:
    b = Box()
    bad: list[str] = []
    ts = [Thread(target=write, args=(b, w)) for w in (1, 2)] + [Thread(target=read, args=(b, bad)) for _ in range(2)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(bad, len(b.table), len(b.items), b.name in ("n1", "n2"))


if __name__ == "__main__":
    main()
