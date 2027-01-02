# snakehead: mode=python
# An __eq__ that changes the set it is compared for: typed class, operations of dynamic code.
class K:
    def __init__(self, x, h):
        self.x = x
        self.h = h

    def __repr__(self):
        return f"K{self.x}"

    def __hash__(self):
        return self.h

    def __eq__(self, other):
        if ACT:
            ACT.pop()()
        return self.x == other.x


ACT = []


def main():
    big = {K(i, i) for i in range(3000)}
    ACT.append(lambda: big.clear())
    big.add(K(-1, 2900))
    print(big, len(big))
    ops = ["add", "discard", "in", "|=", "&=", "-=", "^=", "|", "&", "-", "^", "<=", "=="]
    for op in ops:
        for act in range(4):
            s = {K(i, i % 3) for i in range(5)}
            t = {K(i, i % 3) for i in range(3, 9)}
            acts = [lambda: s.clear(), lambda: s.add(K(50, 1)), lambda: s.discard(K(1, 1)), lambda: [s.add(K(100 + i, i)) for i in range(20)]]
            ACT[:] = [acts[act]]
            x = K(77, 1)
            r = None
            try:
                if op == "add":
                    s.add(x)
                elif op == "discard":
                    s.discard(x)
                elif op == "in":
                    r = x in s
                elif op == "|=":
                    s |= t
                elif op == "&=":
                    s &= t
                elif op == "-=":
                    s -= t
                elif op == "^=":
                    s ^= t
                elif op == "|":
                    r = s | t
                elif op == "&":
                    r = s & t
                elif op == "-":
                    r = s - t
                elif op == "^":
                    r = s ^ t
                elif op == "<=":
                    r = s <= t
                else:
                    r = s == t
            except RuntimeError as e:
                print(e)
            ACT[:] = []
            print(op, act, s, t, r)


main()
