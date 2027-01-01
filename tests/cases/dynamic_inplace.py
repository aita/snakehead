# snakehead: mode=python
# x op= v changes the set, dict or list itself; its object and index are evaluated once.
def main():
    s = {1, 2}
    a = s
    s |= {3}
    s &= {2, 3, 4}
    s -= {4}
    s ^= {9}
    print(a == s, sorted(a), sorted(s))
    d = {1: 2}
    e = d
    d |= {3: 4}
    print(e, d)
    xs = [1]
    ys = xs
    xs += [2]
    xs *= 2
    print(xs, ys)
    q = [{1}]
    r = q[0]
    q[0] |= {5}
    print(q, r)
    h = Holder()
    h.s |= {4}
    h.xs += [2]
    print(h.s, h.xs, h.first == h.xs)
    q[pick()] |= {6}
    n = 5
    n -= 2
    n *= 3
    n |= 8
    n ^= 1
    n &= 13
    print(q, n)
    v = V(1)
    w = v
    v -= 2
    v |= 7
    print(v.x, w.x)
    for bad in [1, "a", None]:
        try:
            t = {1}
            t |= bad
            print(t)
        except TypeError as e:
            print("TypeError")


def pick():
    print("pick")
    return 0


class Holder:
    def __init__(self):
        self.s = {1}
        self.xs = [1]
        self.first = self.xs


class V:
    def __init__(self, x):
        self.x = x

    def __isub__(self, n):
        self.x -= n
        return self

    def __or__(self, n):
        return V(self.x | n)


main()
