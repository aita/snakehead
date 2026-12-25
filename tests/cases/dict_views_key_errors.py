"""Loops over the views of a dict whose keys' __eq__ may raise: making a view runs no method of a key."""


class K1:
    def __init__(self, n: int) -> None:
        self.n = n

    def __hash__(self) -> int:
        return hash(self.n)

    def __eq__(self, o: object) -> bool:
        if self.n > 5:
            raise ValueError("eq")
        return isinstance(o, K1) and o.n == self.n


def f(m: dict[K1, int]) -> int:
    t = 0
    for k, v in m.items():
        t += k.n + v
    for k in m:
        t += k.n
    for w in m.values():
        t += w
    return t


print(f({K1(1): 2, K1(3): 4}))

d = {K1(1): 2}
try:
    print(K1(9) in d, d[K1(1)])
    d[K1(17)] = 1
    for i in range(20):
        d[K1(i)] = i
    print(f(d))
except ValueError as e:
    print(e, len(d))
