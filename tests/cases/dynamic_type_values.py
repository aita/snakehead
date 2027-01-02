# snakehead: mode=python
class P:
    def __init__(self, x):
        self.x = x


class Q(P):
    pass


def make(t, v):
    return t(v)


t = Q
print(t.__name__, t)
print(type(Q(1)) is t, t == Q, t is P)
print(make(P, 3).x)
print([P, Q])
d = {P: 1, Q: 2}
print(d[Q])
print(hasattr(t, "nothing"))
