"""The CPython twin of the controls test's host API (controls.hpp, controls.pyi)."""
from __future__ import annotations


def _several[T](x: T | list[T]) -> list[T]:
    return list(x) if isinstance(x, list) else [x]   # (as it is at one moment, whatever another thread does to it)


class Button:
    def __init__(self, name: str = "", keys: str | list[str] = [], *, hold: float = 0.0) -> None:
        self._text = f"{name}[{'+'.join(_several(keys))}]"
        self._hold = hold

    def text(self) -> str:
        return self._text

    def hold(self) -> float:
        return self._hold


class Controls:
    def __init__(self) -> None:
        self._made = 0

    def button(self, *keys: str, pad: str | list[str] = [], mouse: str | list[str] = []) -> Button:
        self._made += 1
        return Button(f"keys={'+'.join(keys)} pad={'+'.join(_several(pad))} mouse={'+'.join(_several(mouse))}")

    def made(self) -> int:
        return self._made

    def longest(self, *of: Button) -> Button | None:
        return max(of, key=lambda b: len(b.text()), default=None)


def total(xs: float | list[float], scale: float = 1.0) -> float:
    t = 0.0
    for x in _several(xs):
        t += x
    return t * scale


def _int64(n: int) -> int:
    if not -2**63 <= n < 2**63:
        raise OverflowError("int too big to convert")
    return n


def sum(start: int, *xs: int) -> int:
    for x in [_int64(x) for x in xs]:
        start += x
    return start


def count(*flags: bool) -> int:
    return len([f for f in flags if f])


def weigh(*xs: int) -> int:
    n = 0
    for x in xs:
        n = n * 10 + x
    return n


def clamp(n: int, *, low: int = 0, high: int = 100) -> int:
    return low if n < low else high if n > high else n


def held(*keys: str, pad: str | list[str] = []) -> bool:
    return len(keys) + len(_several(pad)) > 2


def find(*names: str) -> int:
    at = 0
    for n in names:
        if not n:
            raise ValueError("an empty name")
        at += len(n)
    return at
