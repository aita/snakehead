# SPDX-License-Identifier: MIT
# An __eq__ that changes the dict which is being searched: CPython starts the search again.
class Box:
    def __init__(self) -> None:
        self.d: dict[Key, int] = {}
        self.armed = False


BOX = Box()


class Key:
    def __init__(self, n: int, name: str) -> None:
        self.n = n
        self.name = name

    def __eq__(self, other: object) -> bool:
        if BOX.armed:
            BOX.armed = False
            for i in range(200):   # the table is made again while it is searched
                BOX.d[Key(1000 + i, "x" + str(i))] = i
        return isinstance(other, Key) and self.n == other.n and self.name == other.name

    def __hash__(self) -> int:
        return self.n % 8


class Clear:
    def __init__(self) -> None:
        self.d: dict[Key2, int] = {}
        self.armed = False


CLEAR = Clear()


class Key2:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        if CLEAR.armed:
            CLEAR.armed = False
            CLEAR.d.clear()
        return isinstance(other, Key2) and self.n == other.n

    def __hash__(self) -> int:
        return 1


def main() -> None:
    d = BOX.d
    for i in range(5):
        d[Key(8 * i, "k" + str(i))] = i
    BOX.armed = True
    print(d.get(Key(32, "k4"), -1), len(d))
    BOX.armed = True
    d[Key(40, "new")] = 7
    print(len(d), d[Key(40, "new")])
    e = CLEAR.d
    for i in range(5):
        e[Key2(i)] = i
    CLEAR.armed = True
    print(e.get(Key2(4), -1), len(e))
    for i in range(5):
        e[Key2(i)] = i
    CLEAR.armed = True
    e[Key2(3)] = 9
    print(len(e), [k.n for k in e])


main()


# Of two equal elements a & b keeps the smaller set's, b's where the sizes are equal.
def signs(s: set[float]) -> list[float]:
    return sorted(s)


a = {0.0, 1.0}
b = {-0.0, 1.0}
c = {-0.0}
print(signs(a & b), signs(b & a), signs(a & c), signs(c & a), signs(a | c), signs(c | a), signs(a - {1.0}))
a &= c
print(signs(a))
f = frozenset([0.0, 2.0]) & frozenset([-0.0])
print(sorted(f))
