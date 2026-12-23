import traceback


class Loud(Exception):
    def __str__(self) -> str:
        return "loud"

    def __repr__(self) -> str:
        return "Loud!"


class Bad(Exception):
    def __repr__(self) -> str:
        raise KeyError("in repr")


class Wrap(Exception):
    def __init__(self, e: Exception, n: int) -> None:
        super().__init__(e, n)
        self.n = n


def show(e: Exception) -> None:
    try:
        print(str(e), "|", repr(e), "|", f"{e}")
    except KeyError as k:
        print("KeyError", k)


errors: list[Exception] = [ValueError(Loud("a")), Wrap(Loud("b"), 1), RuntimeError([Loud("c")]), KeyError(Loud("d")),
                           ValueError(Bad("e")), ValueError(1, Bad("f"), Loud("g")), ValueError(ValueError(Loud("h"))),
                           ValueError(None, Loud("i")), Bad("j")]
for x in errors:
    show(x)
try:
    raise ValueError(Loud("k")) from RuntimeError(1, Loud("l"))
except ValueError as v:
    print("".join(traceback.format_exception_only(v)), end="")
