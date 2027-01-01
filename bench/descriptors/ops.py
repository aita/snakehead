# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""The ns of one turn of a loop that reads or writes an attribute of each kind: python bench/descriptors/measure.py."""
import sys
import time


class Plain:
    def __init__(self):
        self.x = 1


class Prop:
    def __init__(self):
        self._x = 1

    @property
    def x(self):
        return self._x

    @x.setter
    def x(self, v):
        self._x = v


class Data:
    """a data descriptor that keeps its value in a field of the object"""

    def __get__(self, obj, owner=None):
        return obj._x

    def __set__(self, obj, v):
        obj._x = v


class HasData:
    x = Data()

    def __init__(self):
        self._x = 1


class Named:
    """a data descriptor that keeps its value under a name it is given, as libraries' do"""

    def __set_name__(self, owner, name):
        self.name = "_" + name

    def __get__(self, obj, owner=None):
        if obj is None:
            return self
        return getattr(obj, self.name)

    def __set__(self, obj, v):
        setattr(obj, self.name, v)


class HasNamed:
    x = Named()

    def __init__(self):
        self.x = 1


class NonData:
    def __get__(self, obj, owner=None):
        return 1


class HasNonData:
    x = NonData()


class Lazy:
    """a non-data descriptor that gives way to the value it stores"""

    def __init__(self, f):
        self.f = f
        self.name = f.__name__

    def __get__(self, obj, owner=None):
        v = self.f(obj)
        obj.__dict__[self.name] = v
        return v


class HasLazy:
    @Lazy
    def x(self):
        return 1


def empty(o, n):
    t = 0
    for i in range(n):
        t += 1
    return t


def read_plain(o, n):
    t = 0
    for i in range(n):
        t += o.x
    return t


def read_prop(o, n):
    t = 0
    for i in range(n):
        t += o.x
    return t


def read_data(o, n):
    t = 0
    for i in range(n):
        t += o.x
    return t


def read_named(o, n):
    t = 0
    for i in range(n):
        t += o.x
    return t


def read_nondata(o, n):
    t = 0
    for i in range(n):
        t += o.x
    return t


def read_lazy(o, n):
    t = 0
    for i in range(n):
        t += o.x
    return t


def read_shadowed(o, n):
    t = 0
    for i in range(n):
        t += o.x
    return t


def write_plain(o, n):
    for i in range(n):
        o.x = 1
    return n


def write_prop(o, n):
    for i in range(n):
        o.x = 1
    return n


def write_data(o, n):
    for i in range(n):
        o.x = 1
    return n


def write_named(o, n):
    for i in range(n):
        o.x = 1
    return n


def write_nondata(o, n):
    for i in range(n):
        o.x = 1
    return n


def best(f, o, n):
    t = 1e9
    for _ in range(5):
        a = time.perf_counter()
        r = f(o, n)
        b = time.perf_counter()
        assert r == n
        t = min(t, b - a)
    return t / n * 1e9


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 300000
    shadowed = HasNonData()
    shadowed.x = 1
    for name, f, o in [
        ("empty loop", empty, None),
        ("read plain", read_plain, Plain()),
        ("read property", read_prop, Prop()),
        ("read data", read_data, HasData()),
        ("read data, named", read_named, HasNamed()),
        ("read non-data", read_nondata, HasNonData()),
        ("read non-data, value stored by __get__", read_lazy, HasLazy()),
        ("read non-data, value stored by obj.x = v", read_shadowed, shadowed),
        ("write plain", write_plain, Plain()),
        ("write property", write_prop, Prop()),
        ("write data", write_data, HasData()),
        ("write data, named", write_named, HasNamed()),
        ("write non-data", write_nondata, HasNonData()),
    ]:
        print(name, round(best(f, o, n), 2), sep="\t")


main()
