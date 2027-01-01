# snakehead: mode=python
class P:
    def __init__(self, x):
        self.x = x

    @property
    def double(self):
        return self.x * 2

    @property
    def bad(self):
        raise AttributeError("nope")


def f(o):
    return o.double + 1


print(f(P(4)))
print(P(2).double)
p = P(3)
print(getattr(p, "double"))
print(hasattr(p, "double"), hasattr(p, "bad"))
print(getattr(p, "bad", "dflt"))
try:
    p.double = 5
except AttributeError as e:
    print(e)
try:
    setattr(p, "double", 5)
except AttributeError as e:
    print(e)
try:
    print(p.bad)
except AttributeError as e:
    print("caught", e)


class Q(P):
    def __init__(self, x):
        super().__init__(x)

    @property
    def triple(self):
        return self.x * 3


q = Q(5)
print(q.double, q.triple, f(q))
print(hasattr(q, "double"), getattr(q, "triple"))
try:
    q.double = 1
except AttributeError as e:
    print(e)
