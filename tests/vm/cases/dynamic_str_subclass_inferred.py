# snakehead: mode=python
# str(x), f"{x}" and the like in functions whose types are found: an object of a class below str stays one
class T(str):
    def own(self):
        return "own " + self


class A:
    def __str__(self):
        return T("x")

    def __repr__(self):
        return T("r")


a = A()


def g1(a):
    return str(a)


def g2(a):
    return f"{a}"


def g3(a):
    return "%s" % a


def g4(a):
    return format(a)


def g5(a):
    return repr(a)


def g6(a):
    return "{}".format(a)


for g in [g1, g2, g3, g4, g5, g6]:
    print(type(g(a)).__name__, g(a).own())


def keep(a):
    s = str(a)
    t = f"{a}"
    u = "%r" % a
    return [s, t, u]


print([type(x).__name__ for x in keep(a)], [x.own() for x in keep(a)])
x = str(a)
print(type(x).__name__, x.own())


class H:
    def __init__(self, a):
        self.s = f"{a}"
        self.t = str(a)


h = H(a)
print(type(h.s).__name__, type(h.t).__name__, h.s.own())
d = {k: str(a) for k in range(2)}
print(type(d[0]).__name__, d[1].own())
ms = list(map(str, [a, a]))
print([type(m).__name__ for m in ms], ms[0].own())


def joined(xs):
    return [str(x) for x in xs]


print([type(x).__name__ for x in joined([a, 1, "s"])], ",".join(joined([a, 1])))


def plainly(n):
    return f"{n}", str(n), "%s" % n


print(plainly(3), plainly("s"))
