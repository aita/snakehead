"""What the program gives the modules of tests/loading/plugins/across."""
from __future__ import annotations
import across_dyn
from typing import Any, Callable, Iterator, Iterable, Optional
LOG: list[int] = []
ROWS: list[list[int]] = [[1]]   # (of a type that dynamic code cannot take: no error until it is used)
class P:
    def __init__(self, n: int) -> None:
        self.n = n
def cb(f: Callable[[P], P]) -> str:
    try:
        return "got " + str(f(P(3)).n)
    except ValueError as e:
        return "caught " + str(e)
def cb2(f: Callable[[P], P]) -> str:
    try:
        r = f(P(1))
        LOG.append(100)
        return str(r.n)
    finally:
        LOG.append(7)
def cb3(f: Callable[[P], None]) -> str:
    try:
        f(P(1))
    except Exception as e:
        return "caught " + type(e).__name__
    return "none"
def cb4(f: Callable[[P], Optional[P]]) -> str:
    r = f(P(1))
    return "none" if r is None else str(r.n)
KEPT: list[Any] = []
def keep(x: Any) -> None:
    KEPT.append(x)
def show(x: Any) -> str:
    return across_dyn.show(x)
def ret(x: Any) -> Any:
    return x
class ApiError(Exception):
    def __init__(self, code: int) -> None:
        super().__init__(f"code {code}")
        self.code = code
def fail(n: int) -> None:
    raise ApiError(n)
def code(e: ApiError) -> int:
    return e.code
def call(f: Callable[[int], None]) -> str:
    try:
        f(1)
    except ValueError as e:
        return "caught " + str(e)
    return "none"
def raises(x: Any) -> None:
    raise ValueError(x, 1)
def info(e: ValueError) -> str:
    return str(e)
