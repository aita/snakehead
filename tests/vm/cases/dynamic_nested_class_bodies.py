# snakehead: mode=python
"""Classes inside classes whose bodies compute, what the outer body does with them, and attributes that a function gives a class."""
log = []


def note(x):
    log.append(x)
    return x


class A:
    a = note("a")

    class B:
        b = note("b")
        c = [b, note("c")]

        def get(self):
            return self.b, self.c

    B.d = note("d")
    e = B.c + [note("e")]
    C = B

    class Z(B):
        z = note("z")
        b = note("b2")


print(log)
print(A.B().get(), A.B.d, A.e, A.C is A.B, A.Z.z, A.Z().get(), A.Z.d)


class D:
    class E:
        v = 1

    E.v = 5
    w = E.v


print(D.E.v, D.w, D().w)


class F:
    pass


def give():
    F.r = 4
    D.E.s = 5
    return F.r, D.E().s


print(give(), F().r)


def local(n):
    class G:
        pass

    G.q = n
    return G().q, G.q


print(local(1))
