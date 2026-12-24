# SPDX-License-Identifier: MIT
"""Explicit Any (SPEC.md 3.2) in the VM: one NaN-boxed word (docs/design/microcontroller.md,
4.4). Boxed, stored, passed and returned; tested with isinstance() and read back; ints beyond
48 bits, negative ints, floats (inf, nan, -0.0), bools, None, strs, list[Any], dict[str, Any] and
objects; a field of type Any; snakehead.narrow()'s TypeError."""
from typing import Any

from snakehead.types import narrow


class Point:
    def __init__(self, x: int, y: int) -> None:
        self.x = x
        self.y = y

    def __repr__(self) -> str:
        return f"Point({self.x}, {self.y})"


class Box:
    def __init__(self, value: Any) -> None:
        self.value: Any = value


def describe(v: Any) -> str:
    if v is None:
        return "None"
    if isinstance(v, bool):
        return "bool " + str(v)
    if isinstance(v, int):
        return "int " + str(v) + " doubled " + str(v * 2)
    if isinstance(v, float):
        return "float " + repr(v)
    if isinstance(v, str):
        return "str " + v.upper()
    if isinstance(v, list):
        return "list of " + str(len(v))
    if isinstance(v, dict):
        return "dict with " + ", ".join(sorted(v.keys()))
    if isinstance(v, Point):
        return "point " + str(v.x + v.y)
    return "other"


def first(v: list[Any]) -> Any:
    return v[0]


def total(values: list[Any]) -> float:
    t = 0.0
    for v in values:
        if isinstance(v, bool):
            continue
        if isinstance(v, int):
            t += v
        elif isinstance(v, float):
            t += v
    return t


def main() -> None:
    big = 2**60 + 7
    values: list[Any] = [0, 1, -1, 140737488355327, -140737488355328, 140737488355328, big, -big,
                         1.5, -0.0, float("inf"), float("nan"), True, False, None, "hi",
                         [1, 2], {"b": 1, "a": 2}, Point(3, 4)]
    for v in values:
        print(describe(v))
    print(len(values[:15]), describe(values[3]))
    print(total(values[:14]))
    print(describe(first(values[6:])))
    m: dict[str, Any] = {"n": 41, "s": "x", "f": 0.25}
    n = m["n"]
    if isinstance(n, int):
        print(n + 1)
    m["n"] = "changed"
    print(describe(m["n"]), describe(m))
    b = Box(12)
    if isinstance(b.value, int):
        print("field", b.value + 1)
    b.value = Point(1, 2)
    print(describe(b.value))
    try:
        print(narrow(int, m["s"]))
    except TypeError as e:
        print("TypeError:", e)
    print(narrow(str, m["s"]) + "!")
    same: Any = values[18]
    print(same is None, values[14] is None, values[0] is None)


if __name__ == "__main__":
    main()
