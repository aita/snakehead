# SPDX-License-Identifier: MIT
# snakehead: mode=python
# holds: same_kind r = Vec
# Classes that say what they are by a method, and an `if` that asks: the side that no object comes to gives nothing.


class Vec:
    def __init__(self, x):
        self.x = x

    def is_point(self):
        """False, always."""
        return False


class Pt:
    def __init__(self, x):
        self.x = x

    def is_point(self):
        return True


class Sub(Vec):
    pass


class Turns(Vec):
    def is_point(self):
        return self.x > 1


class Own(Vec):
    def __init__(self, x):
        self.x = x
        self.is_point = lambda: True


class Changed:
    def is_point(self):
        return False


def same_kind(a, b):
    if b.is_point():
        r = Vec(a.x - b.x)
    else:
        r = Pt(a.x - b.x)
    return r


def guarded(a):
    if not a.is_point():
        return Pt(a.x)
    return Vec(a.x)


def either(a):
    if a.is_point():
        return Pt(a.x)
    return Vec(a.x)


def swapped(a):
    if a.is_point():
        return Pt(1)
    else:
        return Vec(2)


def replaced(a):
    if a.is_point():
        return Pt(1)
    return Vec(2)


def maybe(a):
    if a is None:
        return Vec(0)
    if a.is_point():
        return Vec(1)
    return Pt(2)


def said(x):
    return type(x).__name__


def main():
    r = same_kind(Pt(3), Pt(1))
    print(said(r), r.x)
    r = guarded(Sub(4))
    print(said(r), said(guarded(Vec(1))))
    for a in (Turns(1), Turns(2)):
        print(said(either(a)))
    for a in (Own(1), Vec(1)):
        print(said(swapped(a)))
    print(said(replaced(Changed())))
    Changed.is_point = lambda self: True
    print(said(replaced(Changed())))
    print(said(maybe(None)), said(maybe(Pt(1))))


main()
