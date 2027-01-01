# snakehead: mode=python
# A set replaced or updated during a lookup, and sets made of a dict by the hashes it keeps.
class K:
    def __init__(self, x):
        self.x = x

    def __repr__(self):
        return f"K{self.x}"

    def __hash__(self):
        LOG.append(self.x)
        return 1

    def __eq__(self, other):
        LOG.append((self.x, other.x))
        if ACT:
            ACT.pop()()
        return self.x == other.x


ACT = []
LOG = []


def show(a, b=""):
    print(a, b, LOG)
    LOG.clear()


def main():
    s = {K(1), K(2), K(3)}
    t = {K(3), K(1)}

    def cut():
        nonlocal s
        s &= t

    ACT.append(cut)
    show(K(3) in s, s)
    ACT.append(cut)
    s.add(K(4))
    show(s)
    d = {K(1): 1, K(2): 2, K(3): 3}
    show(d == d, d != d)
    s.update(d)
    show(s)
    show(set(d), frozenset(d))


main()
