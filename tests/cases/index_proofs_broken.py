# SPDX-License-Identifier: MIT
# Lists shortened by what a loop calls (an alias, a closure, the methods the runtime calls, a
# generator, a key function): each index that would be proven in range is checked.
from collections.abc import Callable, Iterator


class Popper:
    """Its methods the runtime calls shorten the list."""

    def __init__(self, xs: list[int], n: int) -> None:
        self.xs = xs
        self.n = n

    def cut(self) -> None:
        if self.xs:
            self.xs.pop()

    def __eq__(self, other: object) -> bool:
        self.cut()
        return False

    def __hash__(self) -> int:
        self.cut()
        return 1

    def __str__(self) -> str:
        self.cut()
        return "p"

    def __enter__(self) -> int:
        self.cut()
        return 1

    def __exit__(self, a: object, b: object, c: object) -> None:
        self.cut()

    @property
    def prop(self) -> int:
        self.cut()
        return 0

    def __lt__(self, other: "Popper") -> bool:
        self.cut()
        return self.n < other.n


def popping(xs: list[int]) -> Iterator[int]:
    while xs:
        xs.pop()
        yield 1


def by(k: int, xs: list[int], p: Popper, f: Callable[[int], int]) -> int:
    t = 0
    ys = xs
    ps = [p]
    d = {p: 1} if k == 100 else {Popper([], 1): 1}
    g = popping(xs)
    n = len(xs)
    if k == 0:
        for i in range(n):
            t += xs[i]
            ys.pop()
    elif k == 1:
        for i in range(len(xs)):
            t += xs[i]
            if p == p:
                t += 1
    elif k == 2:
        for i in range(len(xs)):
            t += xs[i]
            if p in d:
                t += 1
    elif k == 3:
        for i in range(len(xs)):
            t += xs[i]
            t += len(f"{p}")
    elif k == 4:
        for i in range(len(xs)):
            t += xs[i]
            t += f(i)
    elif k == 5:
        for i in range(len(xs)):
            t += xs[i]
            t += next(g, 0)
    elif k == 6:
        for i in range(len(xs)):
            t += xs[i]
            with p as q:
                t += q
    elif k == 7:
        for i in range(len(xs)):
            t += xs[i] + p.prop
    elif k == 8:
        for i in range(len(xs)):
            t += xs[i]
            t += len(sorted([3, 1], key=f))
    elif k == 9:
        for i in range(len(xs)):
            t += xs[i]
            t += sum([f(j) for j in range(1)])
    elif k == 10:
        for i in range(len(xs)):
            t += xs[i]
            ys[:] = ys[1:]
    elif k == 11:
        for i in range(len(xs)):
            t += xs[i]
            del ys[0]
    elif k == 12:
        for i in range(len(xs)):
            t += xs[i]
            ys *= 0
    elif k == 13:
        for i in range(len(xs)):
            for j in range(i, len(xs)):
                t += xs[j]
                xs = xs[:-1]
    elif k == 14:
        for i in range(len(xs)):
            t += xs[i] + xs[i - 1] + xs[-i]
            i += 1
            t += xs[i]
    elif k == 15:
        for i in range(len(xs) - 1, -1, -1):
            t += xs[i] * (i + 1)
            if i == 2:
                ys.clear()
    elif k == 16:
        for i in reversed(range(len(xs))):
            t += xs[i] * (i + 1)
            if i == 2:
                ys.clear()
    elif k == 17:
        for i in range(n):
            if ps == [p, p] or ps.count(p) > 5:
                t += 1
            t += xs[i]
    elif k == 18:
        for i in range(n):
            t += xs[i]
            t += len(set([p]))
    elif k == 19:
        for i in range(n):
            t += xs[i]
            t += len(str(p)) + len("%s" % p) + len("{}".format(p))
    elif k == 20:
        while n > 0:
            n -= 1
            t += xs[n]
            if n == 2:
                xs = [7]
                n = len(xs)
    elif k == 21:
        m = len(xs) - 1
        for i in range(0, m, 2):
            t += xs[i] + xs[i + 1]
            xs.append(1)
            xs = xs[2:]
    elif k == 22:
        for i in range(n):
            xs, zs = [1], xs
            t += xs[i] + len(zs)
    elif k == 23:
        for i in range(n):
            t += xs[i]
            xs = [a for a in xs if a != i]
    elif k == 24:
        for i in range(-2, n):
            t += xs[i] * (i + 3)
    elif k == 25:
        for i in range(n):
            t += xs[i]
        for i in range(n):
            t += xs[i]
            assert i < 3 or f(1) > 0
    elif k == 26:
        for i, x in enumerate(xs):
            t += xs[i] + x
            ys.pop()
    elif k == 27:
        for i in range(n):
            t += xs[i]
            t += min([1, 2], key=f)
    elif k == 28:
        for i in range(n):
            t += xs[i]
            t += sum(map(f, [1]))
    elif k == 29:
        for i in range(n):
            t += xs[i]
            t += [f][0](1)
    return t


def strs(k: int, s: str, n: int) -> str:
    out = ""
    m = len(s)
    for i in range(m):
        out += s[i]
        if k == 0:
            s = s[:-1]
        elif k == 1:
            s += "é"
        elif k == 2 and i + n < m:
            out += s[i + n]
        elif k == 3:
            out += s[i - n]
    return out


def main() -> None:
    for k in range(30):
        xs = [i * i + 1 for i in range(6)]
        p = Popper(xs, k)

        def cut(i: int) -> int:
            if xs:
                xs.pop()
            return 1

        try:
            print(k, by(k, xs, p, cut), xs)
        except IndexError as e:
            print(k, e, xs)
    for k in range(4):
        for n in (1, 5, -3):
            try:
                print(strs(k, "ab漢def", n))
            except IndexError as e:
                print(k, n, e)


main()
