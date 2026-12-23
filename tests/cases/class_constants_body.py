"""Constants of a class that read the ones before them, as CPython evaluates a class body."""


class A:
    a = 1
    b = a
    c = [a, b]
    d = {"k": c}
    e = len(c) + a
    f = f"{a}{c}"
    h = -a if a > 0 else a
    t = True
    s = "x" "y"
    u = s * 2
    v = [x + 1 for x in c]


class B(A):
    c = A.c + [9]
    t = False


for o in [A(), B()]:
    print(o.a, o.b, o.c, o.d, o.e, o.f, o.h, o.t, o.s, o.u, o.v)
A.c.append(5)
print(A.d["k"], B.c, B.d)
