# The calls a dict makes to its keys' __hash__ and __eq__ are CPython's: one __hash__ an
# operation, none when the table grows or is copied, and __eq__ only of a key with the same
# hash that is not the same object. One that raises leaves the dict as it was.


class V:
    def __init__(self, x: int, h: int) -> None:
        self.x = x
        self.h = h

    def __repr__(self) -> str:
        return f"V({self.x})"

    def __eq__(self, other: object) -> bool:
        print("eq", self.x, end="; ")
        if self.x == 13:
            raise ValueError("unlucky")
        return isinstance(other, V) and self.x == other.x

    def __hash__(self) -> int:
        print("hash", self.x, end="; ")
        if self.x < 0:
            raise ValueError("negative")
        return self.h


def calls() -> None:
    a = V(1, 1)
    b = V(2, 1)
    c = V(3, 9)
    d = {a: 1, b: 2, c: 3}
    print(d)
    print(d[a], d[b], d[V(2, 1)])
    d[c] = 4
    print("set")
    d[c] = d[c] + 1
    print("aug")
    print(d.get(a), d.get(V(4, 1)), d.get(V(4, 1), 7))
    print(d.setdefault(b, 3), d.setdefault(V(5, 1), 3))
    print(d.pop(V(5, 1)), d.pop(V(6, 1), 9), a in d, V(7, 17) in d)
    del d[a]
    print("del")
    e = d.copy()
    print(e == d, len(e))
    e.update({a: 3})
    e.update({b: 5})
    print({k: 0 for k in [a, a, b]})


def grows() -> None:
    d: dict[V, int] = {}
    for i in range(12):
        d[V(100 + i, i)] = i
    print()
    print(len(d), list(d.values()))


def raises() -> None:
    d = {V(1, 1): 1, V(13, 2): 2}
    print(d)
    bad = V(-1, 0)
    late = V(3, 2)
    for i in range(20):
        try:
            if i == 0:
                d[bad] = 1
            elif i == 1:
                print(d[bad])
            elif i == 2:
                print(d.get(bad), "got")
            elif i == 3:
                print(d.get(bad, 4), "got")
            elif i == 4:
                print(d.pop(bad), "popped")
            elif i == 5:
                print(d.pop(bad, 1), "popped")
            elif i == 6:
                print(d.setdefault(bad, 1), "set")
            elif i == 7:
                print(bad in d, "in")
            elif i == 8:
                del d[bad]
            elif i == 9:
                d[bad] = d[bad] + 1
            elif i == 10:
                d[late] = 1
            elif i == 11:
                print(d[late])
            elif i == 12:
                print(d.get(late), "got")
            elif i == 13:
                print(d.pop(late, 1), "popped")
            elif i == 14:
                print(d.setdefault(late, 1), "set")
            elif i == 15:
                print(late in d, "in")
            elif i == 16:
                del d[late]
            elif i == 17:
                print({late: 1, V(13, 2): 1, bad: 1})
            elif i == 18:
                print({k: 1 for k in [late, bad]})
            elif i == 19:
                d.update({late: 2})
            print("done", i)
        except (ValueError, KeyError) as e:
            print(i, type(e).__name__, e, len(d))
    print(d)


# Random operations on keys of few hashes: the calls' log, summed, and the dict.
LOG = [0, 0]


class K:
    def __init__(self, x: int) -> None:
        self.x = x

    def __repr__(self) -> str:
        return str(self.x)

    def __eq__(self, other: object) -> bool:
        LOG[0] = (LOG[0] * 31 + self.x + 1) % 1000003
        LOG[1] += 1
        return isinstance(other, K) and self.x == other.x

    def __hash__(self) -> int:
        LOG[0] = (LOG[0] * 37 + self.x + 1) % 1000003
        LOG[1] += 1
        return self.x % 7 * 8


def random_calls() -> None:
    seed = 12345
    d: dict[K, int] = {}
    for step in range(3000):
        seed = (seed * 1103515245 + 12345) % 2147483648
        op = seed // 65536 % 16
        k = K(seed // 1048576 % 40)
        if op < 6:
            d[k] = step
        elif op < 9:
            if k in d:
                del d[k]
        elif op == 9:
            d.pop(k, 0)
        elif op == 10:
            d.setdefault(k, step)
        elif op == 11 and len(d) > 0:
            d.popitem()
        elif op == 12:
            d = d.copy()
        elif op == 13:
            e = {k: 1, K(3): 2, K(10): 3}
            e.update(d)
            LOG[0] += len(e)
            d.update(e)
        elif op == 14:
            LOG[0] += 1 if d == d.copy() else 0
        elif op == 15 and step % 5 == 0:
            d.clear()
        if step % 300 == 0:
            print(step, LOG, d)


# An __eq__ that changes the dict it is called from
class M:
    def __init__(self, x: int) -> None:
        self.x = x
        self.act = 0

    def __eq__(self, other: object) -> bool:
        act = self.act
        self.act = 0
        if act == 1:
            NOW[0].clear()
        elif act == 2:
            for i in range(30):
                NOW[0][M(100 + i)] = i
        elif act == 3:
            del NOW[0][self]
        return isinstance(other, M) and self.x == other.x

    def __hash__(self) -> int:
        return self.x % 10


NOW: list[dict[M, int]] = []


def changed() -> None:
    for act in range(4):
        d: dict[M, int] = {}
        NOW[:] = [d]
        a = M(1)
        d[a] = 1
        d[M(11)] = 2
        a.act = act
        print(act, d.get(M(11)), len(d))
        a.act = act
        d[M(1)] = 5
        print(sorted([k.x for k in d]), list(d.values())[-1])


def main() -> None:
    calls()
    grows()
    raises()
    random_calls()
    changed()


main()
