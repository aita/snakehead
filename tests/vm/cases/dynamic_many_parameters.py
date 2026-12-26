# SPDX-License-Identifier: MIT
# snakehead: dynamic
# A call of a function with a parameter of each kind: the compiler looks at each once.
from typing import Any, Callable, Iterator, NamedTuple
from dataclasses import dataclass
class H:
    def __init__(self, v: Any) -> None: self.v = v
class HL:
    def __init__(self, v: list[Any]) -> None: self.v = v
@dataclass
class DC:
    a: int
    b: Any
class NT(NamedTuple):
    a: int
    b: Any
class Box[T]:
    def __init__(self, v: T) -> None: self.v = v
def ident_any(x: Any) -> Any: return x
def f(x: Any, xs: list[Any], d: dict[str, Any], s: str, i: int, li: list[int], h: H, hl: HL, dc: DC, nt: NT, bx: Box[Any], ox: Any | None, ux: int | Any, fn: Callable[[Any], Any], it: Iterator[Any], ts: tuple[Any, ...], tt: tuple[int, Any], st: set[str], dl: dict[str, list[Any]], y: Any, ob: object) -> Any: return None
print(f(1, [1], {}, "", 1, [1], H(1), HL([1]), DC(1, 2), NT(1, 2), Box(1), 1, 1, ident_any, iter([1]), (1,), (1, 2), {"a"}, {}, 1, 1))
