"""An exception's args, str() and repr() (C2, SPEC.md 4.2): BaseException.__new__ keeps the
positional arguments as args, with or without an __init__ of the class's own; super().__init__(...)
sets them again; KeyError's str() is the repr of its one argument; a __str__ or __repr__ of the
program's is used wherever the exception is shown, chosen by the object's class."""


class Bad(ValueError):
    pass


class Loud(ValueError):
    def __str__(self) -> str:
        return "LOUD"


class Quiet(Loud):
    pass


class Shown(Exception):
    def __repr__(self) -> str:
        return "Shown!"


class Two(Exception):
    def __init__(self, a: int, b: str) -> None:
        super().__init__(a)
        self.b = b


class Keep(Exception):
    def __init__(self, a: int, b: str = "d") -> None:
        self.b = b


class Reset(Exception):
    def __init__(self, code: int) -> None:
        super().__init__()
        self.code = code


class Wide(Bad):
    def __init__(self, x: float) -> None:
        super().__init__("wide", x, None)


def show(e: BaseException) -> None:
    print(str(e), "|", repr(e), "|", len(e.args))
    print(e)
    print(f"{e} {e!r} {e!s:>12}|")
    print("%s / %r" % (e, e))


def main() -> None:
    show(ValueError("bad", 3))
    show(ValueError("bad"))
    show(ValueError())
    show(ValueError(""))
    show(KeyError("k"))
    show(KeyError("k", 1))
    show(KeyError())
    show(IndexError(7))
    show(Bad("x"))
    show(Bad())
    show(Loud("x"))
    show(Quiet("q", 2))
    show(Shown("s"))
    show(Two(1, "x"))
    show(Keep(1))
    show(Keep(1, "z"))
    show(Keep(1, b="z"))
    show(Reset(5))
    show(Wide(2.5))
    show(ValueError(1.5, None, True, [1, "a", {"k": [2.0]}], 'q"uote'))
    show(RuntimeError(ValueError("inner")))
    show(RuntimeError(KeyError("inner"), 2))
    e = ValueError(2, "two")
    first = e.args[0]
    if isinstance(first, int):
        print(first + 1)
    for a in e.args:
        if isinstance(a, str):
            print("str arg", a)
    try:
        raise Two(3, "y")
    except Exception as caught:
        print(type(caught).__name__, caught, repr(caught))
        if isinstance(caught, Two):
            print(caught.b, len(caught.args))
    try:
        {"a": 1}["missing"]
    except KeyError as k:
        print(k, repr(k), len(k.args))
    try:
        [1][5]
    except IndexError as i:
        print(i, repr(i))
    zero = len(e.args) - 2
    try:
        print(1 // zero)
    except ZeroDivisionError as z:
        print(z, repr(z))


main()
