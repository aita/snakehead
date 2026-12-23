"""Traceback entries and text: recursion (a repeated frame counted), a method, a comprehension,
a closure, a cause's chain, assert, an augmented subscript and format_exc()."""
import traceback
from types import TracebackType


def lines(tb: TracebackType | None) -> list[int]:
    out: list[int] = []
    while tb is not None:
        out.append(tb.tb_lineno)
        tb = tb.tb_next
    return out


def strip(parts: list[str]) -> list[str]:
    out: list[str] = []
    for part in parts:
        for ln in part.split("\n"):
            if ln.strip() != "" and ln.strip().strip("~^") == "":
                continue
            if ln.startswith('  File "'):
                ln = "  File ..." + ln[ln.index('"', 8) + 1:]
            out.append(ln)
    return out


def down(n: int) -> int:
    if n == 0:
        raise ValueError("bottom")
    return down(n - 1) + 1


class Temp:
    def __init__(self, c: float) -> None:
        self.c = c

    def kelvin(self) -> float:
        if self.c < -273.15:
            raise ValueError("too cold")
        return self.c + 273.15


def outer() -> int:
    k = 0

    def inner(x: int) -> int:
        return 10 // (x - k)

    return inner(0)


def chained() -> None:
    try:
        e0: dict[str, int] = {}
        print(e0["x"])
    except KeyError as e:
        raise RuntimeError("wrapped") from e


def main() -> None:
    try:
        down(6)
    except ValueError as e:
        print(lines(e.__traceback__))
        print(strip(traceback.format_tb(e.__traceback__)))
    try:
        t = Temp(-300.0)
        print(t.kelvin())
    except ValueError as e:
        print(lines(e.__traceback__))
    try:
        xs = [10 // k for k in [1, 0]]
        print(xs)
    except ZeroDivisionError as e:
        print(lines(e.__traceback__))
    try:
        outer()
    except ZeroDivisionError as e:
        print(lines(e.__traceback__))
    try:
        chained()
    except RuntimeError as e:
        print(lines(e.__traceback__))
        print(strip(traceback.format_exception(e)))
    try:
        assert len([1]) == 2, "len"
    except AssertionError as e:
        print(lines(e.__traceback__))
    try:
        d: dict[str, int] = {}
        d["a"] += 1
    except KeyError as e:
        print(lines(e.__traceback__))
    try:
        raise ValueError("x")
    except ValueError:
        print(strip([traceback.format_exc()]))


main()
