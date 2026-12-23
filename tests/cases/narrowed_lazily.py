"""A variable given a value where it was None is not None after the if: a module variable, a class
attribute, a parameter, a field."""


class N:
    def __init__(self, k: int) -> None:
        self.k = k


class C:
    cur: N | None = None


g: N | None = None


def lazy() -> int:
    if C.cur is None:
        C.cur = N(4)
    return C.cur.k


def lazy_g() -> int:
    global g
    if g is None:
        g = N(6)
    return g.k


print(lazy(), lazy(), lazy_g())
if g is None:
    g = N(8)
if g is not None:
    print(g.k)
C.cur = None
if C.cur is None:
    C.cur = N(9)
print(C.cur.k)


class M:
    def __init__(self, k: int) -> None:
        self.k = k


def loc(x: M | None) -> int:
    if x is None:
        x = M(4)
    return x.k


class H:
    def __init__(self) -> None:
        self.c: M | None = None

    def f(self) -> int:
        if self.c is None:
            self.c = M(3)
        return self.c.k


print(loc(None), H().f())
