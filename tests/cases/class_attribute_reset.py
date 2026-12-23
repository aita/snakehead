"""A class attribute assigned after a test of it: the variable, not what the test narrowed it to."""


class N:
    def __init__(self, k: int) -> None:
        self.k = k


class C:
    cur: N | None = None
    lim: int | None = 3


def show() -> None:
    print("show")


def a() -> int:
    if C.lim is not None:
        C.lim += 1
        return C.lim
    return 0


def b() -> None:
    C.cur = N(2)
    if C.cur is not None:
        show()
        C.cur = None


print(a(), a())
b()
print(C.cur is None, C.lim)
C.cur = N(4)
if C.cur is not None:
    print(C.cur.k)
    C.cur = None
print(C.cur is None)
