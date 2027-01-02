# snakehead: mode=python
"""An __eq__ of `other: object` in dynamic code is called with every value, whatever its type."""


class K:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, o: object) -> bool:
        print("K.__eq__", type(o).__name__)
        return isinstance(o, K) and o.n == self.n


class All:
    def __eq__(self, o: object) -> bool:
        return True


class Below(K):
    def __eq__(self, o: object) -> bool:
        return o == "below" or super().__eq__(o)


def f(a, b):
    print(a == b, b == a, a != b, a in [b], [a] == [b])


for x in [3, "x", None, [1], K(1), K(2), All()]:
    f(K(1), x)
    f(All(), x)
f(Below(1), "below")
f(Below(1), K(1))
