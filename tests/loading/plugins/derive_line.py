# SPDX-License-Identifier: MIT
"""Classes below another loaded module's, and with several bases."""
from dataclasses import dataclass

import derive_base as x1
import derive_level_api as api
from derive_base import Error, Item, Mixin, NotFound, Outer


class Inner(Outer):
    kind = "inner"

    def __init__(self, name):
        super().__init__(name, 3)
        self.extra = [name]

    def more(self, k):
        return super().more(k) * 10


class Under(x1.Below):
    def step(self, k):
        return -super().step(k)


class Plainer(Outer):
    pass


class Bad(Error):
    pass


class Lost(NotFound):
    def __init__(self, what):
        super().__init__(44, what)
        self.what = what


@dataclass
class Sub(Item):
    size: int = 3


class Star(Mixin, api.Shape):
    pass


class Local:
    def text(self):
        return "local " + super().text()


class Both(Local, Mixin, api.Shape):
    def area(self):
        return super().area() * 2


class Two(Mixin, Outer):
    pass


def fail(e):
    raise e


def main():
    for o in (Inner("i"), Under("u"), Plainer("p", 7), Plainer.make("m")):
        print(o, x1.run(o), o.twice, o.unit(), o, type(o).__name__, isinstance(o, Outer), issubclass(type(o), Outer), sorted(Outer.registry))
    print(Inner.registry is Outer.registry, Inner.kind, Plainer.kind, Outer.step(Inner("q"), 1))
    for e in (Bad(3), Lost("w"), NotFound(1), KeyError("k")):
        print(x1.guard(lambda: fail(e)))
        try:
            fail(e)
        except Lost as x:
            print("lost", x.what, x.code, x)
        except Error as x:
            print("error", x.code, x)
        except Exception as x:
            print("other", x)
    s = Sub("s", ["t"], size=9)
    print(s, s.total(), s == Sub("s", ["t"], size=9), Sub("z").tags, isinstance(s, Item))
    t = Star("star")
    print(t.hello(), t.area(), api.shape(t), isinstance(t, Mixin), isinstance(t, api.Shape))
    b = Both("both")
    print(b.hello(), b.area(), b.text(), api.shape(b), isinstance(b, Local), isinstance(b, Mixin))
    w = Two("two")
    print(w.hello(), w.step(1), isinstance(w, Outer), isinstance(w, Mixin))
