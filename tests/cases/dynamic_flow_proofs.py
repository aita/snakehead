# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What built-ins and operators give is of the type of what they are given: a start, a default, a sentinel's callable, the
digits of round(), an Enum's member. A value that goes through a field of several types to a name of one type is read as that
type where that is proved (docs/design/flow-types.md, 10), and keeps its own type and value."""
from enum import IntEnum, StrEnum


class IE(IntEnum):
    A = 1


class SE(StrEnum):
    A = "x"


class Box:
    def __init__(self, v):
        self.v = v


class Other:
    def __init__(self, v):
        self.v = v


class N:
    def __init__(self, v, nx):
        self.v = v
        self.nx = nx


class Sink:
    def __init__(self):
        self.text = None
        self.flushed = False

    def write(self, s):
        self.text = s if self.text is None else self.text + s

    def flush(self):
        self.flushed = True


class Asked:
    def __init__(self):
        self.times = None

    @property
    def p(self):
        self.times = 1
        return True


def an_int(n):
    return n


def a_float(n):
    return n


def a_str(n):
    return n


def a_node(n):
    return n


def show(v):
    print(repr(v), type(v).__name__)


def one(b):
    return b


def member():
    return SE.A


def words():
    return "w"


def numbers():
    show(an_int(Box(sum([], start=IE.A)).v))
    show(an_int(Box(sum([], True)).v))
    show(an_int(Box(sum([1, 2], start=0.5)).v))
    show(an_int(Box(sum([1, 2], 0.5)).v))
    show(a_float(Box(round(3.7, None)).v))
    show(a_float(Box(round(3.7, ndigits=None)).v))
    show(a_float(Box(round(3.7, 1)).v))
    show(an_int(Box(round(3.7)).v))
    show(an_int(Box(one(True) & one(True)).v))
    show(an_int(Box(one(True) ^ one(True)).v))
    show(an_int(Box(one(True) | one(False)).v))
    show(an_int(Box(one(True) + one(True)).v))
    flag = True
    flag &= one(True)
    show(an_int(Box(flag).v))
    show(an_int(Box(max([], default=2.5)).v))
    show(an_int(Box(min(True, 3)).v))
    show(an_int(Box({1: 2}.get(5, "none")).v))


def iterators():
    show(a_str(Box(next(iter(member, "z"), "b")).v))
    show(an_int(Box(next(iter(words, 5), 7)).v))
    show(an_int(Box(next(iter([]), 1.5)).v))
    show(an_int(Box(next(iter([IE.A]), 7)).v))
    show(an_int(Box(list(enumerate("ab", start=IE.A))[0][0]).v))
    show(a_str(Box(list(zip([1], [SE.A]))[0][1]).v))


def used(x):
    return x is None


def walrus():
    x = N(1, N(0, None))
    if x is not None and ((x := x.nx) is None or x.v) and used(x):
        show(a_node(x))
    show(type(a_node(x)).__name__)
    y = N(1, None)
    if y is not None and ((y := y.nx) is None or y.v) and used(y):
        show(a_node(y))


def calls_back():
    s = Sink()
    print("a", 1, file=s, end="", flush=True)
    show(an_int(Box(s.text).v))
    show(an_int(Box(s.flushed).v))
    a = Asked()
    show(hasattr(a, "p"))
    show(a_str(Box(a.times).v))


others = [Other(1), Other("s"), Other(None)]
print([o.v for o in others])
show(an_int(1))
show(a_float(1.5))
show(a_str("s"))
show(a_node(N(3, None)).v)
numbers()
iterators()
walrus()
calls_back()


# The `break` of an inner loop's else block leaves the outer loop, and the function comes to its end
def through_an_else(k):
    while True:
        for _ in range(k):
            if k > 1:
                break
        else:
            break
        return "a"


show(a_str(Box(through_an_else(2)).v))
none = Box(through_an_else(1))
show(none.v is None)
show(none.v)
