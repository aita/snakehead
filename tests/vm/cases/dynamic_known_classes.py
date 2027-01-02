# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A method called and an attribute read or stored by its name, where few classes of the program have the name: what hides a method, what a
# subclass changes, a field that is not there yet, and values of no such class


class Base:
    kind = "base kind"

    def __init__(self, n):
        self.n = n
        self.any = None

    def step(self, k):
        self.n = self.n + k
        return self.n

    def name(self):
        return "Base"

    def nothing(self):
        self.any = "done"

    def many(self):
        for i in range(self.n % 4):
            yield i

    def optional(self, a, b=5):
        return a, b

    @property
    def shown(self):
        return "shown " + str(self.n)

    @staticmethod
    def fixed(x):
        return x, "fixed"

    @classmethod
    def made(cls, x):
        return cls.__name__, x

    def __private(self):
        return "private"

    def calls_private(self):
        return self.__private()


class Below(Base):
    def name(self):
        return "Below " + str(self.n)


class Hides(Base):
    step = "a class attribute"

    def __init__(self, n):
        super().__init__(n)
        self.name = "a field"


class Below2(Below):
    def step(self, k):
        return "Below2", super().step(k)


class Alone:
    def __init__(self, on):
        if on:
            self.late = "set"
        self.link = None

    def only(self):
        return self.late

    def set_late(self, v):
        self.late = v


class One:
    def __init__(self):
        self.value = 1

    def same(self):
        return "One"


class Two:
    def __init__(self):
        self.value = "two"

    def same(self):
        return "Two"


class Three:
    def __init__(self):
        self.value = 2.5

    def same(self):
        return ["Three"]


class Four:
    def __init__(self):
        self.value = None

    def same(self):
        return None


def tried(f, *args):
    try:
        r = f(*args)
        print(r if not hasattr(r, "__next__") else list(r))
    except Exception as e:
        print(type(e).__name__, e)


def step(o, k):
    return o.step(k)


def step_none(o):
    return o.step()


def name(o):
    return o.name()


def nothing(o):
    r = o.nothing()
    return r, o.any


def many(o):
    return o.many()


def optional(o):
    return o.optional(1)


def optional2(o):
    return o.optional(1, 2)


def shown(o):
    return o.shown


def kind(o):
    return o.kind


def fixed(o):
    return o.fixed(3)


def made(o):
    return o.made(3)


def calls_private(o):
    return o.calls_private()


def only(o):
    return o.only()


def late(o):
    return o.late


def link(o):
    return o.link


def put_link(o, v):
    o.link = v
    return o.link


def put_n(o, v):
    o.n = v
    return o.n


def put_late(o, v):
    o.late = v
    return o.late


def same(o):
    return o.same()


def value(o):
    return o.value


def loops(xs):
    out = []
    for i in range(3):
        for x in xs:
            out.append(x.name())
            if x.step(i):
                out.append(x.n)
    return out


def change(o):
    o.name = lambda: "replaced"
    return 1


def order(o):
    return o.optional(change(o), o.name()), o.name()


def replace_step(o):
    def other(k):
        return "other", k

    o.step = other
    return "changed"


def main():
    objects = [
        Base(1),
        Below(2),
        Hides(3),
        Below2(4),
        Alone(0),
        Alone(1),
        One(),
        Two(),
        Three(),
        Four(),
        None,
        7,
        "text",
        [1],
        {"n": 1},
    ]
    for f in [
        name,
        nothing,
        many,
        optional,
        optional2,
        shown,
        kind,
        fixed,
        made,
        calls_private,
        only,
        late,
        link,
        same,
        value,
        step_none,
    ]:
        print(f.__name__)
        for o in objects:
            tried(f, o)
    for o in objects:
        tried(step, o, 3)
        tried(step, o, "x")
        for v in [None, 5, "v", [1]]:
            if o is None or type(o) in (int, str, list, dict):
                continue
            tried(put_link, o, v)
            tried(put_n, o, v)
            tried(put_late, o, v)
        tried(only, o)
    tried(loops, [Base(1), Below(2), Below2(3)])
    tried(loops, [Base(1), Hides(2)])
    for o in [Base(1), Below(2), Below2(3)]:
        replace_step(o)
        tried(step, o, 1)
        tried(order, o)
        tried(name, o)
        setattr(o, "ste" + "p", lambda k: "by setattr")
        tried(step, o, 1)
        o.nothing = lambda: "of its own"
        tried(nothing, o)
    for o in [Base(1), Below(2)]:
        tried(name, o)


main()
