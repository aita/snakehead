# What a function's own statements do is told apart from what its opaque parts may do: check's raise
# (with an opaque part beside it) fails the check when its raise set leaves ValueError out
# (tests/formal_test.py, controls). A function the checker leaves out (shape: it does not see
# that the match has no way past it) is an opaque part in its callers, and a raise set that rests on
# another function's opaque part is verified given the compiler's.

from collections.abc import Iterator


class Circle:
    def __init__(self, r: int) -> None:
        self.r = r


class Rect:
    def __init__(self, w: int, h: int) -> None:
        self.w = w
        self.h = h


def check(n: int, x: float) -> float:
    if n < 0:
        raise ValueError("n")
    return x * 2.0


def caller(n: int) -> float:
    return check(n, 1.5)


def shape(s: Circle | Rect) -> int:
    match s:
        case Circle(r=r):
            return r
        case Rect(w=w, h=h) if w == h:
            return w
        case Rect(w=w, h=h):
            return w * h


def sizes() -> int:
    return shape(Circle(1)) + shape(Rect(2, 3))


def held(c: Circle) -> int:
    return c.r


def lent() -> int:
    c = Circle(4)
    return held(c)


# keeps the object it is given (refused where it is said to be lent), beside an opaque part
def stored(c: Circle, out: list[Circle], x: float) -> float:
    out.append(c)
    return x / 2.0


# yields what an opaque part gives (refused where the yield is of another type)
def halves(x: float) -> Iterator[float]:
    yield x / 2.0


# loops over a dict that they may change: the RuntimeError of its changed size is the loop's, which
# the body alone shows
def resized(d: dict[int, int]) -> int:
    n = 0
    for k in d:
        d[k + 10] = 0
        n += 1
    return n


def resized_items(d: dict[int, int]) -> int:
    n = 0
    for k, v in d.items():
        d[k + 10] = v
        n += 1
    return n


def main() -> None:
    out: list[Circle] = []
    print(caller(1), sizes(), lent(), stored(Circle(5), out, 3.0), out[0].r, list(halves(1.0)))
    for f in (resized, resized_items):
        try:
            print(f({1: 1}))
        except RuntimeError as e:
            print("RuntimeError", e)


main()
