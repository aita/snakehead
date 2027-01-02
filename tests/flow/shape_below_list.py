# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A class below list: its items by what is appended, stored, added and given, whoever does it.


class Bag(list):
    pass


class Named(Bag):
    """With methods of its own."""

    def first(self):
        return self[0] if self else None

    def put(self, x):
        self.append(x)
        super().append(None)
        return self


class Texts(list):
    def joined(self):
        return "-".join(self)


class Mixed(list):
    pass


class Odd(list):
    def append(self, x):
        list.append(self, str(x))


def loops(b):
    out = []
    for i, x in enumerate(b):
        out.append((i, x))
    return out


def main():
    b = Bag()
    b.append(1)
    b.extend([2.5])
    b[0] = "s"
    print(b, len(b), b[1], b[:1], type(b[:1]).__name__, loops(b), [x for x in b])
    n = Named([1, 2])
    n.put(3)
    print(n, n.first(), n.pop(), n.pop(0), n.index(2), isinstance(n, list), isinstance(n, Bag))
    t = Texts(["a", "b"])
    t += ["c"]
    print(t.joined(), type(t).__name__, t + ["d"], type(t + t).__name__, t * 2, sorted(t, reverse=True))
    m = Mixed()
    m += (1, 2)
    m.extend([None, 5])
    m.insert(0, b"x")
    a, *rest = m
    print(m, a, rest, m == [b"x", 1, 2, None, 5], 5 in m, max([3], [4]), list(m), tuple(m), m.copy())
    add = m.append
    add({})
    print(m[-1], list(map(type, m))[-1].__name__)
    o = Odd()
    o.append(5)
    print(o, o[0])
    if not Bag():
        print("empty")
    x = b if len(b) > 5 else [7]
    print([y for y in x])


main()
