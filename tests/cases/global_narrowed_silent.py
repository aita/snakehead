"""@noraise functions that read a module variable after its test, with only forms between that run no code of
the program: loops over ranges and lists, len(), str(), f-strings, print() of basic values."""

from snakehead.pragma import noraise


class N:
    def __init__(self, n: int) -> None:
        self.n = n
        self.hits = 0
        self.name = "nm"
        self.xs = [1, 2, 3]


cur: N | None = None


def set_cur() -> None:
    global cur
    cur = N(3)


@noraise
def f1(a: N) -> int:
    global cur
    if cur is not None:
        a.hits += 1
        k = 1 if a.hits > 0 else 2
        t = len(a.xs) + len(a.name)
        if a.xs:
            t += 1
        ys = [1, k]
        p = (k, t)
        s = str(k) + f"{a.name}-{k:3}"
        m = min(k, t) + max(1, k, 3)
        if 0 < k < 10:
            t += m
        print(k, s, len(ys), p[0] > 0)
        return cur.n + t
    return 0


@noraise
def f2(a: N) -> int:
    global cur
    if cur is not None:
        t = 0
        for i in range(3):
            t += i * cur.n
        for x in a.xs:
            t += x + cur.n
        while t < 100:
            t += cur.n
            a.hits += 1
        return cur.n + t
    return 0


set_cur()
a = N(1)
print(f1(a), f2(a), a.hits)
