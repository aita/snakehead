# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An int, a float, a bool or a str of dynamic code where a hint says it or None: often enough for compiled code, then ints past 48 bits
class Held:
    def __init__(self, v):
        self.v = v
        self.xs = v

    def an_int(self) -> int | None:
        return self.v

    def a_float(self) -> float | None:
        return self.v

    def a_bool(self) -> bool | None:
        return self.v

    def a_str(self) -> str | None:
        return self.v

    def at(self, i: int) -> int | None:
        return self.xs[i]


def main():
    i, f, b, s, n = Held(3), Held(0.5), Held(True), Held("ab"), Held(None)
    xs = Held([1, None, 2])
    total = 0
    found = 0
    for k in range(3000):
        total += i.an_int() + f.a_float() * 2
        if b.a_bool():
            found += 1
        if s.a_str() == "ab" and n.a_str() is None:
            found += 1
        if n.an_int() is None and n.a_float() is None and n.a_bool() is None:
            found += 1
        x = xs.at(k % 3)
        if x is not None:
            total += x
    print(total, found)
    for v in (7, None, 10**30, -(10**15)):
        print(Held(v).an_int(), end=" ")
    print()
    for v in ([10**20, None], (4, 5), {0: 1, 1: None}):
        h = Held(v)
        for k in (0, 1, -1, 5):
            try:
                print(h.at(k), end=" ")
            except (IndexError, KeyError) as e:
                print(type(e).__name__, e, end=" ")
        print()
    try:
        print(1 + n.an_int())
    except TypeError as e:
        print(e)


main()
