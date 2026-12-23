"""Loops between a test of a module variable and its reads, in which something may run code: a call, an
operator, a text. And variables given a value where they were None."""


class N:
    def __init__(self, n: int) -> None:
        self.n = n

    @property
    def p(self) -> int:
        clear()
        return 1


cur: N | None = None


def clear() -> None:
    global cur
    cur = None


def b(w: int) -> int:
    global cur
    cur = N(1)
    t = 0
    if cur is not None:
        for i in range(3):
            for j in range(2):
                t += cur.n
            if i == 1:
                clear()
    return t


def c(w: int) -> int:
    global cur
    cur = N(1)
    o = N(2)
    t = 0
    if cur is not None:
        for i in range(3):
            t += cur.n
            t += o.p
    return t


def d(w: int) -> int:
    global cur
    cur = N(1)
    t = 0
    if cur is not None:
        while t < 5:
            t += cur.n
            for i in range(2):
                t += 1
            clear()
    return t


def e(w: int) -> int:
    global cur
    if cur is None:
        cur = N(5)
    clear()
    if cur is None:
        cur = N(6)
    t = cur.n
    if cur is None:
        return -1
    clear()
    return t + cur.n


def f(w: int) -> int:
    x: N | None = None if w > 0 else N(1)
    if x is None:
        if w > 1:
            x = N(3)
        else:
            x = N(4)
    t = x.n
    x = None
    if x is None:
        x = N(9)
    for i in range(2):
        if i == 0:
            x = None
    return t


for fn in [b, c, d, e, f]:
    try:
        print(fn(1), fn(2))
    except AttributeError as er:
        print(er)


class Loud:
    def __init__(self) -> None:
        self.items = [1, 2]

    def __iadd__(self, o: int) -> "Loud":
        clear()
        return self

    def __str__(self) -> str:
        clear()
        return "x"


def g(w: int) -> int:
    global cur
    cur = N(1)
    louds = [Loud(), Loud()]
    t = 0
    if cur is not None:
        for i in louds:
            t += cur.n
            print(i)
    return t


def h(w: int) -> int:
    global cur
    cur = N(1)
    x = Loud()
    t = 0
    if cur is not None:
        for i in range(2):
            t += cur.n
            x += i
    return t


def k(w: int) -> int:
    global cur
    cur = N(1)
    xs = [Loud()]
    t = 0
    if cur is not None:
        while t < 3:
            t += cur.n
            s = f"{xs[0]}"
            t += len(s)
    return t


for fn in [g, h, k]:
    try:
        print(fn(1))
    except AttributeError as er:
        print(er)
