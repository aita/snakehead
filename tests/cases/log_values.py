# SPDX-License-Identifier: MIT
"""snakehead.log: what a value of each type becomes, as text and as JSON (docs/design/log.md, section 3)."""
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta, timezone
from enum import Enum, Flag, IntEnum, StrEnum
from typing import Any

from snakehead import i32, log, u8


class Out:
    """A stream: each line without its time, which no two runs share."""

    def write(self, s: str, /) -> int:
        if s.startswith('{"time":'):
            s = "{" + s[s.index(",") + 1:]
        print(s, end="")
        return len(s)


class Color(Enum):
    RED = 1
    BLUE = 2


class Level(IntEnum):
    LOW = 1


class Kind(StrEnum):
    A = "a:b"


class Perm(Flag):
    R = 1
    W = 2


@dataclass
class Point:
    x: int
    password: str


class Named:
    def __init__(self, name: str) -> None:
        self.name = name

    def __repr__(self) -> str:
        return f"Named({self.name!r})"


class Broken:
    def __repr__(self) -> str:
        raise ValueError("no text\nfor it")


class Quiet:
    def __repr__(self) -> str:
        raise KeyError()


def optional(n: int) -> int | None:
    return n if n > 0 else None


def either(n: int) -> int | str:
    return n if n > 0 else "none"


def fail(depth: int) -> None:
    if depth == 0:
        raise ValueError("bad\nvalue")
    fail(depth - 1)


def scalars() -> None:
    log.info("none", x=None, y=True, z=False)
    log.info("ints", a=0, b=-7, c=2**62, d=2**63, e=-(2**64), f=i32(5), g=u8(255))
    log.info("long", n=10**30, m=7**6000)
    log.info("floats", a=1.0, b=-0.0, c=1e300, d=float("inf"), e=float("-inf"), f=float("nan"), g=0.1)
    log.info("strs", a="plain", b="", c="a b", d="a=b", e="it's", f='say "x"', g="tab\there", h="\u00e9\u4e2d\U0001f600", i="back\\slash")
    log.info("odd", a="\u2028", b=chr(0xD800), c="\x1b[31m", d="\x7f", e="\u00a0")
    log.info("unions", a=optional(1), b=optional(0), c=either(1), d=either(0))


def containers() -> None:
    log.info("lists", a=[1, 2, 3], b=[], c=["a", "b c"], d=[1, 2.5, "x", None, True], e=[[1], [2, 3]])
    log.info("tuples", a=(1, "a"), b=(1.5,), c=((1, 2), "z"), d=())
    log.info("dicts", a={"b": 1, "c": {"d": "e f"}}, b={}, c={"a key": 1, "": 2, "x=y": 3})
    xs = [1, 2, 3]
    names = {"one": 1, "two": 2}
    pairs = [(1, "a"), (2, "b")]
    log.info("typed", xs=xs, names=names, pairs=pairs)
    log.info("nested", http={"method": "GET", "headers": {"Cookie": "abc", "Accept": "*/*"}})


def objects() -> None:
    log.info("enums", a=Color.RED, b=Color.BLUE, c=Level.LOW, d=Kind.A, e=Perm.R, f=Perm.R | Perm.W, g=Perm(0))
    log.info("enum list", xs=[Color.RED, Color.BLUE])
    log.info("objects", p=Point(1, "seen"), n=Named("a b"), ns=[Named("x"), Named("y")], by={"k": Named("z")})
    log.info("broken", b=Broken(), q=Quiet(), bs=[Broken()])
    log.info("bytes", a=b"a\x00b", b=bytearray(b"xyz"))
    log.info("datetimes", a=datetime(2026, 12, 24, 9, 57, 16), b=datetime(2026, 12, 24, 9, 57, 16, 5, tzinfo=timezone.utc), c=date(2026, 1, 2),
             d=time(1, 2, 3), e=time(1, 2, 3, 40))
    log.info("deltas", a=timedelta(seconds=1.5), b=timedelta(days=-1, microseconds=1), c=timedelta(days=999999999), d=timedelta(0),
             e=[timedelta(hours=3)])


def held(x: Any) -> None:
    log.info("any", x=x, xs=[x, x])


def anys() -> None:
    held(1)
    held(2**70)
    held("a b")
    held([1, [2, "x"]])
    held({"token": 1, "secret": 2, "deep": [{"API_KEY": 3}]})
    held(Named("in an any"))
    held(None)


def exceptions() -> None:
    try:
        fail(1)
    except ValueError as e:
        log.error("failed", error=e)
        log.error("in a list", errors=[e])
        e.add_note("a note\nof two lines")
        log.error("noted", error=e, after=1)
    try:
        try:
            fail(0)
        except ValueError as e:
            raise KeyError("k") from e
    except KeyError as e:
        log.error("caused", error=e)
    try:
        try:
            fail(0)
        except ValueError:
            raise KeyError()
    except KeyError as e:
        log.error("while handling", error=e)
    log.error("never raised", error=OSError("no such file"))


def cycles() -> None:
    xs: list[Any] = [1]
    xs.append(xs)
    log.info("list", xs=xs)
    d: dict[str, Any] = {"a": 1}
    d["self"] = d
    d["xs"] = [d, d]
    log.info("dict", d=d)
    same = [1]
    log.info("twice", a=[same, same])
    a, b = ValueError("a"), ValueError("b")
    linked(a, b)
    linked(b, a)
    log.error("errors", error=a)
    top = ValueError("0")
    for i in range(1, 12):
        e = ValueError(str(i))
        linked(e, top)
        top = e
    log.error("deep", error=top)


def linked(e: ValueError, cause: ValueError) -> None:
    try:
        raise e from cause
    except ValueError:
        pass


def main() -> None:
    log.configure(sink=log.tee((log.DEBUG, log.Text(Out(), time=False)), (log.DEBUG, log.Json(Out()))))
    scalars()
    containers()
    objects()
    anys()
    exceptions()
    cycles()


if __name__ == "__main__":
    main()
