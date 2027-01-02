# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Methods whose name the program stores: on an object, as a field, as a class attribute of the class or of one below. A
call and a read go by CPython's whole look-up, done before the arguments run."""


class A:
    def __init__(self):
        self.n = 1

    def run(self):
        return "A.run"

    def calls(self):
        return self.run()


class B(A):
    run = 5


class C(A):
    def run(self):
        return "C.run"


class D(C):
    def __init__(self):
        super().__init__()
        self.run = lambda: "field"


def other():
    return "other"


def typed():
    a = A()
    before = a.run()
    a.run = other
    return before, a.run(), a.calls()


def through(o):
    r = [o.run() if callable(o.run) else o.run]
    o.run = other
    r.append(o.run())
    r.append(o.calls())
    return r


def by_class():
    out = []
    for k in [A, C]:
        o = k()
        out.append(o.run())
    b = B()
    out.append(b.run)
    try:
        out.append(b.calls())
    except TypeError as e:
        out.append(str(e))
    d = D()
    out += [d.run(), d.calls()]
    return out


print(typed())
for o in [A(), B(), C(), D()]:
    print(through(o))
print(by_class())
