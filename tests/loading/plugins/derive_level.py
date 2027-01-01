# SPDX-License-Identifier: MIT
import derive_level_api as api


class Bound(api.Knob):
    @property
    def value(self):
        return super().value

    @value.setter
    def value(self, v):
        print("set", v)
        self._v = min(v, 10.0)

    @staticmethod
    def unit():
        return "cm"

    @classmethod
    def label(cls):
        return "bound " + cls.__name__ + " " + super().label()


class Fixed(api.Knob):
    @property
    def value(self):
        return 3.0


class Below(Bound):
    pass


class Kilo(api.Unit):
    scale = 1000

    @staticmethod
    def factor(by=2):
        return by * 1000

    @classmethod
    def total(cls, a, b=1.5):
        return super().total(a, b) * 2 + cls.scale


class Own(api.Unit):
    """Another __init__, which takes what cls(...) gives."""
    def __init__(self, n, name="own"):
        super().__init__(n + 1, name + "!")

    @classmethod
    def of(cls, n):
        u = super().of(n)
        u.name += "of"
        return u


class Fewer(api.Unit):
    def __init__(self):
        super().__init__(0)


class Lower(Kilo):
    @classmethod
    def make(cls):
        return cls(3), cls.factor(1), __class__.__name__


class K(api.Unit):
    x = 1


def inherited():
    u = K(1)
    print(K.scale)
    print(getattr(K, "again")(u).n)
    print(K.again(u).n)
    print(hasattr(K, "zz"), hasattr(K, "again"), hasattr(K, "of"), hasattr(K, "scale"))


def attempt(f):
    try:
        print(f())
    except TypeError as e:
        print("TypeError", e)


def main():
    for u in (api.Unit(1), Kilo(1), Own(1), Lower(4)):
        print(api.units(u), type(u).of(3).n, type(u).total(1.0), u.total(2.0, b=2.0), type(u).factor(3))
    m = Lower.make()
    print(m[0].n, type(m[0]).__name__, m[1:], Lower(1).make()[2], type(Lower.pair(1)[0]).__name__)
    attempt(lambda: Fewer.of(1))
    attempt(lambda: api.units(Fewer()))
    for c in (api.Knob, Bound, Below):
        k = c(1.0)
        print(api.turn(k, 4.0), api.turn(k, 40.0), api.text(k), k.text(), k.value, c.unit(), c.label(), type(c.make(3.0)).__name__)
        k.value = 5.0
        print(k.value)
    f = Fixed()
    print(api.text(f))
    try:
        api.turn(f, 1.0)
    except AttributeError as e:
        print(e)
    inherited()
