"""Explicit Any (specification 3.2): mixed values in list[Any] and dict[str, Any], fields,
parameters and results of type Any, each narrowed with isinstance before it is used."""
from typing import Any


class Shape:
    def __init__(self, name: str) -> None:
        self.name = name

    def area(self) -> float:
        return 0.0


class Square(Shape):
    def __init__(self, side: float) -> None:
        super().__init__("square")
        self.side = side

    def area(self) -> float:
        return self.side * self.side


class Slot:
    def __init__(self, value: Any) -> None:
        self.value = value


def describe(v: Any) -> str:
    if v is None:
        return "none"
    if isinstance(v, bool):
        return f"bool {v}"
    if isinstance(v, int):
        return f"int {v + 1}"
    if isinstance(v, float):
        return f"float {v * 2.0}"
    if isinstance(v, str):
        return "str " + v.upper()
    if isinstance(v, list):
        return f"list of {len(v)}: " + ", ".join([describe(x) for x in v])
    if isinstance(v, dict):
        return "dict " + ", ".join([k + "=" + describe(v[k]) for k in v])
    if isinstance(v, Shape):
        return f"{v.name} {v.area()}"
    return "other"


def first(xs: list[Any]) -> Any:
    return xs[0]


def total(xs: list[Any]) -> int:
    n = 0
    for x in xs:
        if isinstance(x, int) and not isinstance(x, bool):
            n += x
    return n


def bump(v: Any) -> Any:
    if isinstance(v, int):
        v += 10
    return v


def main() -> None:
    sq = Square(3.0)
    xs: list[Any] = [1, 2.5, "two", True, None, sq, [3, "four"]]
    for x in xs:
        print(describe(x))
    xs.append({"k": 1, "j": [None]})
    print(describe(xs[-1]))
    print(len(xs), total(xs))

    config: dict[str, Any] = {"width": 640, "title": "game", "scale": 1.5, "fullscreen": False}
    config["shape"] = Shape("circle")
    w = config["width"]
    if isinstance(w, int):
        print("width", w * 2)
    title = config.get("title", "untitled")
    if isinstance(title, str):
        print("title", title)
    missing = config.get("depth", None)
    print("depth missing", missing is None)
    for key, value in config.items():
        print(key, describe(value))

    s = Slot(5)
    if isinstance(s.value, int):
        print("slot", s.value + 1)
    s.value = "text"
    if isinstance(s.value, str):
        print("slot", s.value)
    s.value = sq
    print("same object", s.value is sq, s.value is not sq)
    if isinstance(s.value, Square):
        print("side", s.value.side)

    a = first(xs)
    if isinstance(a, int):
        print("first", a)
    print(describe(bump(5)), describe(bump("x")))

    nested: list[Any] = [[1, [2, [3]]]]
    depth = 0
    cur: Any = nested
    while isinstance(cur, list) and len(cur) > 0:
        depth += 1
        cur = cur[-1]
    print("depth", depth, describe(cur))


if __name__ == "__main__":
    main()
