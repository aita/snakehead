# bytes, a bytearray and tuples stored as Any, and read back where isinstance() narrows.
from typing import Any

from snakehead.types import narrow


def kind(x: Any) -> str:
    if isinstance(x, bytes):
        return f"bytes {x!r} {len(x)}"
    if isinstance(x, bytearray):
        x.append(33)
        return f"bytearray {x!r}"
    if isinstance(x, tuple):
        return f"tuple of {len(x)}: " + ", ".join([kind(y) for y in x])
    if isinstance(x, str):
        return "str " + x
    if isinstance(x, bool):
        return "bool"
    if isinstance(x, int):
        return f"int {x + 1}"
    return "None" if x is None else "other"


def matched(x: Any) -> str:
    match x:
        case bytes():
            return "b" + x.hex()
        case bytearray():
            return f"ba{len(x)}"
        case tuple():
            return f"t{len(x)}"
        case _:
            return "?"


def parts(n: int) -> list[Any]:
    out: list[Any] = []
    for i in range(n):
        out.append((str(i), b"x" * i))
    return out


class Box:
    def __init__(self, v: Any) -> None:
        self.v = v

    def size(self) -> int:
        if isinstance(self.v, tuple):
            return len(self.v)
        if isinstance(self.v, bytes):
            return -len(self.v)
        return 0


def main() -> None:
    ba = bytearray(b"xy")
    some: tuple[int, ...] = (1, 2, 3)
    maybe: tuple[str | None, int] = (None, 4)
    print(kind(b"a\x00"), "|", kind(b""), "|", kind(ba), "|", ba)
    print(kind((1, "a")), "|", kind(("a", b"b")), "|", kind(some), "|", kind(maybe), "|", kind(((1, 2), "z")))
    print(kind("s"), "|", kind(3), "|", kind(True), "|", kind(None), "|", kind([1.5]))
    print(matched(b"az"), matched(ba), matched((1, 2)), matched("t"))
    for p in parts(3):
        if isinstance(p, tuple):
            a, b = p[0], p[1]
            print(kind(a), kind(b))
    print(Box((1, 2)).size(), Box(b"abc").size(), Box("x").size())
    d: dict[str, Any] = {"b": b"1", "t": (1, 2)}
    print(kind(d["b"]), kind(d["t"]))
    try:
        narrow(bytes, d["t"])
    except TypeError as e:
        print(e)


main()
