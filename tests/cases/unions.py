"""Written unions: a value of one of several types, narrowed by isinstance() and `is None`
(in an if, its else, a while and after `and`); `int | None` and `str | None`; unions as
parameters, results, fields, list elements and dict values; printing one as CPython does.
The last line indexes past the end of a list held by a union (IndexError)."""
import sys
from dataclasses import dataclass
from enum import Enum


class Kind(Enum):
    RED = 1
    BLUE = 2


@dataclass
class Point:
    x: int
    y: int


class Circle:
    def __init__(self, r: float) -> None:
        self.r = r

    def area(self) -> float:
        return 3.0 * self.r * self.r


def describe(v: int | str | None) -> str:
    if v is None:
        return "nothing"
    if isinstance(v, int):
        return f"int {v + 1}"
    return "str " + v


def size(s: Point | Circle) -> float:
    if isinstance(s, Circle):
        return s.area()
    else:
        return float(s.x * s.y)


def parse(text: str) -> int | str:
    if text[0] >= "0" and text[0] <= "9":
        return int(text)
    return text


def first_word(words: list[str]) -> str | None:
    if len(words) == 0:
        return None
    return words[0]


class Slot:
    def __init__(self) -> None:
        self.held: int | float | None = None

    def put(self, v: int | float) -> None:
        self.held = v


def main() -> None:
    print(describe(None), describe(41), describe("hi"))
    print(size(Point(2, 3)), size(Circle(1.0)))
    for t in ["12", "abc", "7"]:
        p = parse(t)
        print(p, repr(p), str(p), f"<{p}>")
        if isinstance(p, int) and p > 10:
            print("big", p * 2)
    w = first_word(["one", "two"])
    if w is not None:
        print(len(w), w)
    print(first_word([]))
    s = Slot()
    print(s.held)
    s.put(3)
    print(s.held)
    s.put(2.5)
    print(s.held)
    items: list[int | str] = [1, "a", 2]
    total = 0
    for it in items:
        if isinstance(it, int):
            total += it
        else:
            print("skip", it)
    print(total)
    names: dict[str, Kind | None] = {"a": Kind.RED, "b": None}
    for k in names:
        v = names[k]
        print(k, v)
    n: int | None = 3
    while n is not None:
        print("n", n)
        n = n - 1 if n > 0 else None
    q: list[int] | str = [1, 2]
    if isinstance(q, list):
        print(q[len(sys.argv) + 1])


if __name__ == "__main__":
    main()
