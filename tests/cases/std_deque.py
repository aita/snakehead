"""collections.deque from snakehead's standard modules (stdlib/collections.py), against CPython's: the
methods, what changing one while it is iterated does, and the errors."""

from collections import deque
from dataclasses import dataclass


class E:
    def __init__(self, d: "deque[E]") -> None:
        self.d = d

    def __eq__(self, o: object) -> bool:
        if not isinstance(o, E):
            return NotImplemented
        self.d.append(self)
        return False


@dataclass
class P:
    x: int
    y: str


def show(what: str, d: deque[int]) -> None:
    print(what, d, len(d))


def mutate(how: int) -> None:
    d = deque([1, 2, 3])
    try:
        for x in d:
            print("at", x, end=" ")
            if how == 0:
                d.append(x)
            elif how == 1:
                d[0] = 5
            elif how == 2:
                d.rotate(0)
            elif how == 3:
                d.reverse()
            elif how == 4:
                d.clear()
            elif how == 5:
                d.extend([])
            elif how == 6:
                del d[0]
            elif how == 7:
                d.insert(1, 7)
            elif how == 8:
                d.rotate(1)
            elif how == 9:
                d *= 1
            elif how == 10:
                d.popleft()
        print("done")
    except RuntimeError as e:
        print("RuntimeError", e)


def errors() -> None:
    d = deque([1, 2, 3])
    try:
        d.index(9)
    except ValueError as e:
        print(e)
    try:
        d.remove(9)
    except ValueError as e:
        print(e)
    try:
        print(d[3])
    except IndexError as e:
        print(e)
    try:
        d[-4] = 1
    except IndexError as e:
        print(e)
    try:
        del d[7]
    except IndexError as e:
        print(e)
    empty: deque[int] = deque()
    try:
        empty.pop()
    except IndexError as e:
        print(e)
    try:
        empty.popleft()
    except IndexError as e:
        print(e)
    try:
        deque([1], -1)
    except ValueError as e:
        print(e)
    try:
        deque([1], 1).insert(0, 2)
    except IndexError as e:
        print(e)
    q: deque[E] = deque()
    q.append(E(q))
    other = E(q)
    try:
        q.index(other)
    except RuntimeError as e:
        print("index", e)
    try:
        q.count(other)
    except RuntimeError as e:
        print("count", e)
    try:
        q.remove(other)
    except IndexError as e:
        print("remove", e)
    try:
        print(other in q)
    except RuntimeError as e:
        print("in", e)


def main() -> None:
    d = deque(range(10))
    d.rotate(3)
    show("rotate 3", d)
    d.rotate(-4)
    show("rotate -4", d)
    d.rotate(23)
    show("rotate 23", d)
    d.rotate()
    show("rotate", d)
    d.reverse()
    show("reverse", d)
    for i in [0, 4, 9, -1, -5]:
        print(d[i], end=" ")
    print()
    d[2] = 100
    d[-1] = 200
    d[7] += 5
    show("set", d)
    for i in [3, 0, -1]:
        del d[i]
    show("del", d)
    for i in [0, 100, -100, 3, -1]:
        d.insert(i, i)
    show("insert", d)
    print(d.count(100), d.index(100), d.index(-1), 100 in d, 12345 in d, 12345 not in d)
    print(d.index(100, 2), d.index(100, -11, -1))
    d.remove(100)
    show("remove", d)
    c = d.copy()
    print(c == d, c != d, c is d)
    c.append(1)
    print(c == d, c != d)
    c.clear()
    show("clear", c)
    m = deque([1, 2, 3], maxlen=4)
    m.extend([4, 5])
    show("maxlen", m)
    m.extendleft([7, 8])
    show("extendleft", m)
    m += [9, 9]
    show("iadd", m)
    m.extend(m)
    show("extend self", m)
    print(m.copy(), m + deque([5]), m * 3, m * 0)
    m *= 2
    show("imul", m)
    z = deque([1, 2], maxlen=0)
    z.append(3)
    z.appendleft(3)
    show("maxlen 0", z)
    ps = deque([P(1, "a"), P(2, "b")])
    print(ps, P(2, "b") in ps, ps.index(P(2, "b")), ps.count(P(3, "c")))
    ps.remove(P(1, "a"))
    print(ps, ps == deque([P(2, "b")]))
    n: deque[deque[int]] = deque([deque([1]), deque([2])])
    print(n, deque([2]) in n)
    fs = deque([1.5, 2.5])
    print(fs, sum(fs, 0.0), max(fs), sorted(fs, reverse=True), list(map(str, fs)))
    for i, x in enumerate(deque("ab")):
        print(i, x)
    it = iter(d)
    print(next(it), next(it))
    d.pop()
    try:
        next(it)
    except RuntimeError as e:
        print(e)
    for how in range(11):
        mutate(how)
    errors()


main()
