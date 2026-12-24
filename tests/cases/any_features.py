"""Explicit Any beyond containers: dataclass fields, defaults, tuples, function values,
closures, generators, generic functions, unions boxed, @noalloc boxing, and a bool narrowed
with isinstance(x, bool) before int."""
from collections.abc import Callable, Iterator
from dataclasses import dataclass
from typing import Any

from snakehead.pragma import noalloc


@dataclass
class Event:
    kind: str
    payload: Any = None


class Node:
    def __init__(self, label: str) -> None:
        self.label = label
        self.data: Any = None

    def take(self, v: Any) -> None:
        self.data = v

    def data_or(self, default: int) -> int:
        if isinstance(self.data, int):
            return self.data
        return default


def kind_of(v: Any = None) -> str:
    if v is None:
        return "None"
    if isinstance(v, bool):
        return "bool"
    if isinstance(v, int):
        return "int"
    if isinstance(v, float):
        return "float"
    if isinstance(v, str):
        return "str"
    if isinstance(v, list):
        return "list"
    if isinstance(v, dict):
        return "dict"
    if isinstance(v, Node):
        return "Node"
    return "object"


def values() -> Iterator[Any]:
    yield 1
    yield "two"
    yield None


def keep[T](x: T) -> T:
    return x


class Holder[T]:
    def __init__(self, v: T) -> None:
        self.v = v

    def get(self) -> T:
        return self.v


@noalloc
def tag(n: int) -> Any:
    if n > 0:
        return n
    return None


def maybe(n: int) -> int | str | None:
    if n > 0:
        return n
    if n < 0:
        return "negative"
    return None


def main() -> None:
    e = Event("click", 3)
    print(e.kind, kind_of(e.payload), kind_of(Event("none").payload))
    if isinstance(e.payload, int):
        print("payload", e.payload * 7)

    n = Node("root")
    print(n.data_or(-1))
    n.take(41)
    print(n.data_or(-1))
    n.take(Node("child"))
    if isinstance(n.data, Node):
        print("child", n.data.label)

    pair: tuple[str, Any] = ("answer", 42)
    name, value = pair
    if isinstance(value, int):
        print(name, value)

    f: Callable[[Any], str] = kind_of
    g: Callable[[Any], str] = lambda x: "num" if isinstance(x, (int, float)) else kind_of(x)
    print(f(1.5), f([1]), g(2), g("s"), g(None))

    seen: list[str] = []

    def note(v: Any) -> None:
        seen.append(kind_of(v))

    for v in values():
        note(v)
    print(seen)

    k = keep(e.payload)
    if isinstance(k, int):
        print("kept", k)
    h = Holder[Any]("held")
    held = h.get()
    if isinstance(held, str):
        print(held)

    print(kind_of(tag(5)), kind_of(tag(0)))
    for i in [1, -1, 0]:
        print(kind_of(maybe(i)))

    flags: list[Any] = [True, 1, False, 0]
    ints = 0
    bools = 0
    for x in flags:
        if isinstance(x, bool):
            bools += 1
        elif isinstance(x, int):
            ints += x + 1
    print("bools", bools, "ints", ints)

    m: dict[str, Any] = {}
    m["n"] = 1
    m["n"] = m["n"]
    c = m.setdefault("c", "x")
    print(kind_of(c), len(m), "n" in m)
    p = m.pop("n")
    print(kind_of(p), len(m))

    # a comprehension's condition narrows its element; a narrowed value stored as Any again
    # keeps its own type (a bool narrowed to int stays a bool)
    mixed: list[Any] = [3, "a", 4.0, True, 5]
    small = [x * 2 for x in mixed if isinstance(x, int) and not isinstance(x, bool)]
    print(small, kind_of())
    again: list[Any] = []
    for x in mixed:
        if isinstance(x, int):
            again.append(x)
    print([kind_of(x) for x in again])


if __name__ == "__main__":
    main()
