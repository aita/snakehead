"""Reflective writes while the collector marks (step 1b, the review's test): setattr() and
reflect.set() store new objects into fields of every kind that holds a reference (a str, a
list[Any], a dict[str, Any], an Any, a class reference and an optional one) of objects that
live across the steps, moving existing objects between them. The driver (reflect_gc_run.cpp; run.py under
CPython) takes a collector step after each step, in the collector's test mode, which stops
the program if a mark missed an object: each store must go through the write barrier."""
from dataclasses import dataclass, field
from typing import Any

from snakehead import reflect


class Item:
    def __init__(self, n: int) -> None:
        self.n = n


@dataclass
class Holder:
    text: str = ""
    items: list[Any] = field(default_factory=list)
    table: dict[str, Any] = field(default_factory=dict)
    anything: Any = None
    item: Item = field(default_factory=lambda: Item(0))
    maybe: Item | None = None


@dataclass
class State:
    holders: list[Holder] = field(default_factory=list)
    steps: int = 0


def new_state() -> State:
    s = State()
    for _ in range(8):
        s.holders.append(Holder())
    return s


def fresh(kind: str, i: int) -> Any:
    if kind == "text":
        return "t" + str(i)
    if kind == "items":
        xs: list[Any] = [Item(i), "x" + str(i)]
        return xs
    if kind == "table":
        d: dict[str, Any] = {"k": Item(i), "s": str(i)}
        return d
    if kind == "anything":
        return Item(i)
    return Item(i)


def step(s: State, i: int) -> None:
    """One step: an object moved by name from a field of one holder into the same field of
    another (which the mark may have scanned already, while the object is not yet marked: only
    the write barrier keeps it), and a new value into the field it left."""
    names = ["text", "items", "table", "anything", "item", "maybe"]
    name = names[i % len(names)]
    a = s.holders[i % len(s.holders)]
    b = s.holders[(i * 5 + 3) % len(s.holders)]
    old: Any = getattr(a, name)
    if i % 2 == 0:
        setattr(a, name, fresh(name, i))
        setattr(b, name, old)
    else:
        reflect.set(a, name, fresh(name, i))
        reflect.set(b, name, old)
    for _ in range(2):
        Item(-1)   # garbage
    s.steps += 1


def report(s: State) -> str:
    total = 0
    for h in s.holders:
        total += len(h.text) + len(h.items) + len(h.table) + h.item.n
        a = h.anything
        if isinstance(a, Item):
            total += a.n
        m = h.maybe
        if m is not None:
            total += m.n
        for x in h.items:
            if isinstance(x, Item):
                total += x.n
        for v in h.table.values():
            if isinstance(v, Item):
                total += v.n
    return f"steps {s.steps}, total {total}"
