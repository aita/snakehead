# snakehead: mode=python
# The results of operators on sets of dynamic code, made in one allocation, have CPython's order, and elements of a class
# are compared in its order.
# a | b, a & b, a - b and a ^ b of sets of many sizes, whose elements lie as in CPython: in tables that grew one element at a
# time, in ones made for their size, and in ones with places that were given back.


def mixed(text: str, total: int) -> int:
    return hash(f"{total} {text}")   # (of a seed that the tests set)


SIZES = [0, 1, 2, 4, 5, 6, 18, 19, 20, 51, 76, 77, 78, 307]

LOG = []


class K:
    def __init__(self, x):
        self.x = x

    def __repr__(self):
        return f"K{self.x}"

    def __hash__(self):
        return self.x % 7

    def __eq__(self, other):
        LOG.append(self.x)
        return self.x == (other.x if isinstance(other, K) else other)


def make(kind, n, start, step, holes):
    out = set()
    if kind == "all":
        for x in (None, 1.5, (1, "a"), 2 ** 70, True):
            out.add(x)
    for i in range(n):
        x = start + i * step
        if kind == "str" or (kind == "all" and i % 5 == 4):
            out.add(f"w{x}")
        elif kind == "class" and i % 4 == 1:
            out.add(K(x))
        else:
            out.add(x)
    if holes:
        for x in list(out)[::3]:
            out.discard(x)
        out.add(-1)
        out.add(-2)
    return out


def main():
    for kind in ("int", "str", "all", "class"):
        sizes = SIZES[:9] if kind == "class" else SIZES
        for n in sizes:
            total = 0
            for k, m in enumerate(sizes):
                start, step = ((n // 2, 1), (4096, 1), (3, 64))[(k + n) % 3]
                holes = (k + n // 3) % 4
                a = make(kind, n, 0, 1, holes & 1)
                b = make(kind, m, start, step, holes & 2)
                total = mixed(f"{a | b}{a & b}{a - b}{a ^ b}{b & a}{b - a}{a.union(b)}{a.union(b, [1, 7])}{a.intersection(b)}{a.difference(b)}", total)
                a |= b
                total = mixed(f"{a}", total)
            print(kind, n, total, len(LOG))
            LOG.clear()


main()
