# Any: a value boxed as Any, isinstance tests of it, a read as a type after a test.
from typing import Any


def describe(v: Any) -> str:
    if isinstance(v, int):
        return "int " + str(v + 1)
    if isinstance(v, str):
        return "str " + v
    if v is None:
        return "none"
    return "other"


def width(v: Any) -> int:
    if isinstance(v, str):
        return len(v)
    return 0


def main() -> None:
    a: Any = 3
    b: Any = "xy"
    print(describe(a), describe(b), describe(None), describe(1.5), width(b), width(a))
