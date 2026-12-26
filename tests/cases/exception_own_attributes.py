# SPDX-License-Identifier: MIT
# The attributes an exception has from its built-in base (args, __cause__, code, errno...) are set in their place there, by
# __init__ or anywhere else: str(), repr() and the reads through the base see them
from dataclasses import dataclass


@dataclass
class Point:
    x: int


class Shown:
    def __repr__(self) -> str:
        return "<shown>"


class Field(Exception):
    def __init__(self, m: str) -> None:
        super().__init__(m)
        self.args = ("field", m)
        self.m = m


class Early(ValueError):
    def __init__(self, n: int) -> None:
        self.args = (n, n)
        self.n = n
        super().__init__(n)  # (sets args again)


class Code(SystemExit):
    def __init__(self, n: int) -> None:
        super().__init__("text")
        self.code = n if n > 0 else "none"


class Failed(OSError):
    def __init__(self, n: int, what: str) -> None:
        super().__init__(what)
        self.errno = n
        if n > 5:
            self.strerror = what
            self.filename = "f" + what


class Done(StopIteration):
    def __init__(self, p: Point) -> None:
        super().__init__()
        self.value = p


class Coded(Exception):
    """(code and value are fields of a class that no SystemExit or StopIteration is above)"""

    def __init__(self, code: int, value: str) -> None:
        super().__init__(code)
        self.code = code
        self.value = value


def outside(e: Exception) -> None:
    e.args = (Shown(), Point(2), 1.5, None)


def as_base(e: BaseException) -> str:
    return f"{e} {e!r} {len(e.args)}"


def caused() -> None:
    try:
        try:
            raise KeyError("first")
        except KeyError as e:
            new = Field("second")
            new.__cause__ = e
            new.__context__ = None
            raise new
    except Field as e:
        print(repr(e.__cause__), repr(e.__context__), e.__suppress_context__)
        e.__suppress_context__ = False
        e.__cause__ = None
        print(e.__cause__ is None, e.__suppress_context__)


def main() -> None:
    f = Field("m")
    print(as_base(f), f.m)
    outside(f)
    print(as_base(f))
    print(as_base(Early(3)))
    for c in [Code(3), Code(0)]:
        print(as_base(c), c.code)
    for o in [Failed(2, "a"), Failed(7, "b")]:
        print(as_base(o), o.errno, o.strerror)
    d = Done(Point(4))
    print(as_base(d), isinstance(d.value, Point))
    k = Coded(5, "v")
    print(as_base(k), k.code + 1, k.value)
    q = SystemExit(2)
    q.args = (5,)
    print(q.code, q)
    q.code = 6
    print(q.code, q)
    caused()
    raise Code(9)


main()
