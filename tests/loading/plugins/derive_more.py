# SPDX-License-Identifier: MIT
import copy
import traceback

import derive_api as api
import derive_shapes
from derive_shapes import Star


class Comet(Star):
    """Below another loaded module's class."""

    def __init__(self, name):
        super().__init__(name, 6, 1)
        self.tail = [name]

    def area(self):
        return super().area() + 0.5

    def __enter__(self):
        self.tail.append("in")
        return self

    def __exit__(self, t, e, b):
        self.tail.append(t.__name__ if t else None)
        return True

    def __lt__(self, other):
        return self.name < other.name


class Lazy(api.Shape):
    """What it has before its base's __init__ is there after it."""

    def __init__(self):
        self.early = {"a": 1}
        self.note("first")
        super().__init__("lazy", 2)
        self.note("second")

    def note(self, x):
        self.early[x] = len(self.early)

    def __getattr__(self, name):
        if name.startswith("dyn_"):
            return name[4:]
        raise AttributeError("no " + name)


class Fails(api.Shape):
    def __init__(self, n):
        super().__init__("fails", n)
        if n > 1:
            raise ValueError("too many")

    def area(self):
        raise KeyError("area")


class Rows(api.Table):
    def rows(self):
        for i in range(3):
            yield i * self.width

    def names(self, *more, sep=";"):
        return [sep.join(more)] + super().names(*more, sep="-")

    def pick(self, key, default=None):
        return super().pick(key, default) or "none of " + key


class Broken(api.Table):
    def pick(self, key, default=None):
        return 1 // 0


class Old(api.Loose):
    def both(self, a, b=2, *rest, **kws):
        return "new", super().both(a, b, *rest, **kws)

    @property
    def size(self):
        return super().size + 1


class Outer:
    """A class of its own that makes others."""

    def make(self):
        class Inner(api.Plugin):
            title = "inner"

            def run(self, x):
                return x * 100

        return Inner()


def main():
    c = Comet("halley")
    with c as d:
        print(d is c, api.show(c), c.points)
        raise ValueError("lost")
    print(c.tail, issubclass(Comet, Star), isinstance(c, derive_shapes.Star))
    print([x.name for x in sorted([c, Comet("a"), Comet("b")])])
    lazy = Lazy()
    print(lazy.early, lazy.dyn_x, lazy.name, api.show(lazy))
    try:
        lazy.other
    except AttributeError as e:
        print(e)
    f = Fails(1)
    for what in (lambda: Fails(2), f.area, lambda: api.show(f), lambda: api.label_of(f)):
        try:
            print(what())
        except (ValueError, KeyError) as e:
            print(type(e).__name__, e)
    r = Rows(4)
    print(list(r.rows()), api.table(r), r.names("a", "b"), r.pick("x"), r.pick("x", "y"))
    print(api.table(api.Table(2)))
    o = Old(5)
    print(o.both(1), o.both(1, 2, 3, k=4), o.size, api.loose(o))
    try:
        api.table(Broken(1))
    except ZeroDivisionError:
        lines = [x for x in traceback.format_exc().splitlines() if x.startswith("  File")]
        print([x.rsplit(" ", 1)[1] for x in lines])
    p = Outer().make()
    print(api.work(p, 2), type(p).__name__)
    twin = copy.copy(c)
    twin.tail = 1
    twin.size = 9
    print(type(twin).__name__, c.tail, twin.size, c.size, twin.points, api.show(twin))
    kept = []
    for i in range(20000):
        s = Star(str(i), i % 7)
        s.itself = s
        if i % 1000 == 0:
            kept.append(s)
    print(len(kept), sum(s.area() for s in kept), kept[3].itself.name)
    print({c: 1}[c], c in [c], c == c, c != Comet("halley"), bool(c), {type(c): 2}[Comet])
