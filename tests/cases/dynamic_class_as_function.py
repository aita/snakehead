# snakehead: mode=python
# A class as the function of map(), or as a key: its __init__ allocates while the caller holds what no variable does.


class V:
    def __init__(self, x):
        self.y = [str(i) for i in range(3)]
        self.x = x

    def __add__(self, o):
        more = [V(0) for i in range(3)] if self.x >= 0 and o.x > 0 else []
        return V(self.x + o.x + len(more) - len(more))

    def __lt__(self, o):
        return self.x < o.x


def gen(n):
    for i in range(n):
        yield V(i)


print(sum(gen(5), V(1)).x, sum(map(V, [1, 2, 3]), V(0)).y)
print(sum([V(1), V(2)], V(0)).x, max(map(V, [1, 3, 2])).x, min(gen(3), key=lambda v: -v.x).y)
print(sorted([3, 1, 2], key=V), max([3, 1, 2], key=V), [v.y for v in map(V, "ab")])
