# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A lambda beside a parameter that takes an iterator is checked twice, two functions of one name and place: the check ends.
from collections.abc import Callable, Iterator
from typing import Any, NamedTuple
from dataclasses import dataclass
class H:
    def __init__(self, v: Any) -> None:
        self.v: Any = v
class HL:
    def __init__(self, v: list[Any]) -> None:
        self.v: list[Any] = v
@dataclass
class DC:
    a: int
    b: int
class NT(NamedTuple):
    a: int
    b: int
class Box[T]:
    def __init__(self, v: T) -> None:
        self.v: T = v
def ident_any(n: Any) -> Any:
    return n
def f(x: Any, xs: list[Any], d: dict[str, Any], s: str, i: int, li: list[int], h: H, hl: HL, dc: DC, nt: NT, bx: Box[Any], ox: Any | None, ux: int | Any, fn: Callable[[Any], Any], it: Iterator[Any], ts: tuple[Any, ...], tt: tuple[int, Any], st: set[str], dl: dict[str, list[Any]], y: Any, ob: object) -> Any:
    sorted(xs, key=lambda q: 1)
    return None
def main() -> None:
    f(1, [1], {}, "", 1, [1], H(1), HL([1]), DC(1, 2), NT(1, 2), Box(1), 1, 1, ident_any, iter([1]), (1,), (1, 2), {"a"}, {}, 1, 1)
if __name__ == "__main__":
    main()
