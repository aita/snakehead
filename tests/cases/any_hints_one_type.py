# SPDX-License-Identifier: MIT
"""Any as a hint in an ordinary module: a name that holds values of one type alone is held as that type; what is printed stays."""
from typing import Any


def rows(xs: list[Any], d: dict[str, Any]) -> list[Any]:
    out: list[Any] = []
    for x in xs:
        if isinstance(x, str):
            d[x] = len(x)
            out.append(x)
    return out


class Box:
    held: Any

    def __init__(self, held: Any) -> None:
        self.held = held
        self.seen: dict[str, Any] = {}


def show(x: Any) -> str:
    if isinstance(x, int):
        return "int " + str(x)
    if isinstance(x, str):
        return "str " + x
    return "other"


d: dict[str, Any] = {}
print(len(rows(["a", "bc"], d)), len(d))
b = Box(3)
h = b.held
if isinstance(h, int):
    print(h + 1)
print(show(3), show("x"), show(2.5), show(None))
xs: list[Any] = [1, 2.5]
for x in xs:
    if isinstance(x, int):
        print(x)
    elif isinstance(x, float):
        print(x)
