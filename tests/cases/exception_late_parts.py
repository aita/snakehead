# What an exception holds is made when it is first looked at (runtime/include/snakehead/exceptions.hpp): args, the text of a
# KeyError's key, the traceback
import traceback
from typing import Any


class Own(Exception):
    pass


class Twice(ValueError):
    def __init__(self, text: str) -> None:
        super().__init__(text + "!")
        self.first = text


def shown(args: tuple[Any, ...]) -> str:
    out = "("
    for a in args:
        text = repr(a) if isinstance(a, str) else str(a) if isinstance(a, int) else "?"
        out += text + ","
    return out + ")"


def index(i: int) -> int:
    return [1, 2, 3][i]


def lookup(d: dict[int, int], k: int) -> int:
    return d[k]


def named(d: dict[str, int], k: str) -> int:
    return d[k]


def deep(n: int) -> int:
    if n == 0:
        raise Own("at the end")
    return deep(n - 1) + 1


def lines(e: BaseException) -> list[tuple[str, int]]:
    return [(f.name, f.lineno or 0) for f in traceback.extract_tb(e.__traceback__)]


def show(e: BaseException) -> None:
    print(type(e).__name__, str(e), repr(e), shown(e.args), len(e.args))


def text_first(e: BaseException) -> None:
    print(str(e))
    print(repr(e))
    print(shown(e.args))


kept: list[BaseException] = []
for k in range(9):
    try:
        if k == 0:
            index(7)
        elif k == 1:
            lookup({1: 2}, -5)
        elif k == 2:
            lookup({1: 2}, 10**30)
        elif k == 3:
            named({"a": 1}, 'it\'s "é"\n')
        elif k == 4:
            named({"a": 1}, "")
        elif k == 5:
            raise Twice("two")
        elif k == 6:
            print(1 // (k - 6))
        elif k == 7:
            raise ValueError("")
        else:
            deep(4)
    except Exception as e:
        kept.append(e)
        show(e)
        text_first(e)
        print(lines(e))
for one in kept:
    print(type(one).__name__, shown(one.args), len(lines(one)))


# raised again: the entries go on from where they were, looked at in between or not
def again(e: BaseException) -> None:
    raise e


def through(look: bool) -> None:
    try:
        index(3)
    except IndexError as e:
        if look:
            print(lines(e))
        again(e)


for look in [False, True]:
    try:
        through(look)
    except IndexError as e:
        print(lines(e), shown(e.args))
        try:
            raise e
        except IndexError as same:
            print(lines(same), same is e)

# args set again, and a context whose exception nobody looked at before
try:
    try:
        lookup({}, 4)
    except KeyError:
        raise Own(4)
except Own as e:
    c = e.__context__
    print(
        shown(e.args),
        repr(e),
        repr(c),
        shown(c.args) if c is not None else None,
        lines(c) if c is not None else None,
    )
    e.args = ("other", 2)
    print(e, shown(e.args))
    e.args = ()
    print(repr(e), shown(e.args))
try:
    raise Own("with", 2, 3.5)
except Own as e:
    print(e, e.with_traceback(None).__traceback__ is None)
