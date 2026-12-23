# An augmented assignment to an item changes the object it read (an alias sees it) and stores it
# back, where the value may have moved or removed the item.
def show(xs: list[list[int]]) -> list[int]:
    xs.clear()
    return [9]


def shift(xs: list[list[int]]) -> list[int]:
    xs.insert(0, [])
    return [9]


class C:
    def __init__(self) -> None:
        self.v = [1]


def swap(c: C) -> list[int]:
    c.v = [5]
    return [6]


def drop(d: dict[str, list[int]]) -> list[int]:
    d.pop("a")
    return [3]


def main() -> None:
    a = [[1]]
    try:
        a[0] += a.pop(-1)
        print("no", a)
    except IndexError as e:
        print(e, a)
    a = [[1], [2]]
    b = a[0]
    try:
        a[0] += show(a)
        print("no", a)
    except IndexError as e:
        print(e, a, b)
    a = [[1], [2]]
    b = a[0]
    a[0] += shift(a)
    print(a, b)
    b.append(77)
    print(a, b)
    c = C()
    old = c.v
    c.v += swap(c)
    print(c.v, old)
    old.append(77)
    print(c.v)
    d = {"a": [1]}
    old = d["a"]
    d["a"] += drop(d)
    print(d, old)
    old.append(77)
    print(d)
    s = [{1}]
    try:
        s[0] |= s.pop()
        print("no", s)
    except IndexError as e:
        print(e, s)
    n = [1, 2]
    try:
        n[1] += n.pop()
        print("no", n)
    except IndexError as e:
        print(e, n)


main()


class Key:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Key) and self.x == other.x

    def __hash__(self) -> int:
        return self.x


# the object itself is changed: an alias sees it
def aliases() -> None:
    ds = [{"a": 1}]
    d = ds[0]
    ds[0] |= {"b": 2}
    print(d, ds)
    bs = [bytearray(b"ab")]
    b = bs[0]
    bs[0] += b"cd"
    bs[0] *= 2
    print(b, bs)
    ks = {Key(1): [1], Key(2): [2]}
    k = ks[Key(1)]
    ks[Key(1)] += [5]
    print(k, ks[Key(1)])
    ss = {1: {1, 2, 3}}
    s = ss[1]
    ss[1] &= {2, 3, 4}
    ss[1] -= {2}
    print(s, ss)
    xs = [[1]]
    x = xs[0]
    xs[0] *= 3
    print(x, xs)


aliases()


class D:
    def __init__(self) -> None:
        self.b = bytearray(b"ab")
        self.d = {"a": 1}


G = bytearray(b"g")


def places() -> None:
    c = D()
    b = c.b
    c.b += b"cd"
    c.b *= 2
    print(b, c.b)
    d = c.d
    c.d |= {"x": 2}
    print(d, c.d)
    m = {1: bytearray(b"m")}
    x = m[1]
    m[1] += b"n"
    m[1] *= 2
    print(x, m)
    global G
    g = G
    G += b"h"
    G *= 2
    print(g, G)
    y = bytearray(b"y")
    z = y
    y += b"z"
    y *= 3
    print(z, y)
    w = bytearray(b"w")

    def f() -> bytes:
        nonlocal w
        w = bytearray(b"other")
        return b"!"

    w2 = w
    w += f()
    print(w, w2)
    print(z, y)
    ds = {1: {"a": 1}}
    q = ds[1]
    ds[1] |= {"b": 1}
    print(q, ds)
    e = q
    e |= {"c": 1}
    print(q)


places()
