"""The special methods of an object that run between a test of a module variable and a read of it, in
the same expression or before it."""

from collections.abc import Iterator


class Bag:
    def __iter__(self) -> Iterator[int]:
        global cur
        cur = None
        return iter([1])

    def __len__(self) -> int:
        global cur
        cur = None
        return 1

    def __getitem__(self, i: int) -> int:
        global cur
        cur = None
        return i

    def __eq__(self, o: object) -> bool:
        global cur
        cur = None
        return True

    def __bool__(self) -> bool:
        global cur
        cur = None
        return True


class N:
    def __init__(self, k: int) -> None:
        self.k = k


cur: N | None = None
bag = Bag()


def f(w: int) -> int:
    global cur
    cur = N(5)
    if cur is not None:
        if w == 0:
            return len([len(bag), cur.k])
        if w == 1:
            return len(bag) + cur.k
        if w == 2:
            return bag[0] + cur.k
        if w == 3:
            return (1 if bag == bag else 0) + cur.k
        if w == 4:
            return cur.k if bag else 0
        if w == 5:
            for x in bag:
                return cur.k + x
        if w == 6:
            return max(len(bag), cur.k)
        if w == 7:
            t = (len(bag), cur.k)
            return t[1]
        if w == 8:
            if bag:
                return cur.k
        if w == 9:
            x = bag[1]
            return cur.k + x
        if w == 10:
            return sum(x for x in bag) + cur.k
        if w == 11 and bag and cur.k:
            return 3
        if w == 12:
            g = lambda: cur.k if cur is not None else -1
            len(bag)
            return g()
        if w == 13:
            return [0, len(bag)][1] * cur.k
        if w == 14:
            return 0
    return 0


for w in range(15):
    try:
        print(w, f(w))
    except AttributeError as e:
        print(w, e)
