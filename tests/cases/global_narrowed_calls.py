"""A narrowed module variable is read again unchecked only where no call may have come between the
test and the read: here one has, in every place it can."""


class N:
    def __init__(self, n: int) -> None:
        self.n = n

    def go(self) -> int:
        global cur
        cur = None
        return self.n


cur: N | None = None


def clear() -> bool:
    global cur
    cur = None
    return True


def show(f: str, k: int) -> None:
    print(f, k)


def a1() -> int:
    global cur
    cur = N(1)
    if cur is not None and clear():
        return -1
    cur = N(2)
    if cur is not None and clear():
        return cur.n
    return 0


def a2() -> int:
    global cur
    cur = N(3)
    if cur is not None:
        k = cur.go()
        return k + cur.n
    return 0


def a3() -> int:
    global cur
    cur = N(4)
    t = 0
    if cur is not None:
        for i in range(3):
            t += cur.n
            if i == 1:
                clear()
    return t


def a4() -> int:
    global cur
    cur = N(5)
    if cur is not None:
        return cur.go() + cur.n
    return 0


def a5() -> int:
    global cur
    cur = N(6)
    if cur is None:
        return 0
    if len("ab") == 2:
        clear()
    return cur.n


def a6() -> int:
    global cur
    cur = N(7)
    while cur is not None:
        t = cur.n
        clear()
        t += cur.n
        return t
    return 0


def a7() -> int:
    global cur
    cur = N(8)
    if cur is not None:
        try:
            clear()
        finally:
            print(cur.n)
    return 0


for f in [a1, a2, a3, a4, a5, a6, a7]:
    try:
        print(f())
    except AttributeError as e:
        print("AE", e)
