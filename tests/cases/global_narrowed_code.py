"""What runs code of the program between a test of a module variable and a read of it: a property, an
operator, a truth, an iteration, a yield, a text. The read is checked then."""

from collections.abc import Iterator


class N:
    n = 1

    def __init__(self, k: int) -> None:
        self.k = k

    def __str__(self) -> str:
        global cur
        cur = None
        return "N"

    @property
    def p(self) -> int:
        global cur
        cur = None
        return 1


cur: N | None = None


def gen() -> Iterator[int]:
    global cur
    cur = N(5)
    if cur is not None:
        yield 1
        yield cur.k


def text() -> int:
    global cur
    cur = N(6)
    if cur is not None:
        s = f"{cur}"
        return cur.k + len(s)
    return 0


def prop() -> int:
    global cur
    cur = N(7)
    if cur is not None:
        t = cur.p
        return cur.k + t
    return 0


def same() -> int:
    global cur
    cur = N(8)
    if cur is not None:
        return cur.p + cur.k
    return 0


g = gen()
print(next(g))
cur = None
try:
    print(next(g))
except AttributeError as e:
    print(e)
for f in [text, prop, same]:
    try:
        print(f())
    except AttributeError as e:
        print(e)
