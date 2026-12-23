"""A module variable narrowed by a test, then changed by a function the code calls: read again, it is
checked (CPython raises AttributeError or TypeError there)."""


class C:
    def __init__(self, n: int) -> None:
        self.n = n


class D(C):
    def low(self) -> int:
        return -self.n


LAST: C | None = None
U: int | str | None = 1


def clear() -> None:
    global LAST, U
    LAST = None
    U = "s"


def kept() -> str:
    global LAST, U
    LAST = C(1)
    U = 5
    if LAST is not None:
        n = LAST.n
        clear()
        try:
            return str(LAST.n)
        except AttributeError as e:
            print(n, e)
    return ""


def sub() -> int:
    global LAST
    LAST = D(4)
    if isinstance(LAST, D):
        k = LAST.low()
        clear()
        try:
            return LAST.low()
        except AttributeError as e:
            print(k, e)
    return 0


print("start")
print(kept())
print(sub())
LAST = C(2)
if LAST is not None:
    print(LAST.n)
    clear()
    try:
        print(LAST.n)
    except AttributeError as e:
        print("top", e)


V: int | str = 1


def other() -> None:
    global V
    V = "s"


def member() -> int:
    global V
    if isinstance(V, int):
        other()
        try:
            return V + 1
        except TypeError as e:
            print("TypeError")
    return 0


print(member())
