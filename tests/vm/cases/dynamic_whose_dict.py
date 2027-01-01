# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""An attribute that one class sets, put into the __dict__ of another class's object: that object is no proof of the class."""


class Base:
    pass


class P(Base):
    def __init__(self):
        self.pad = "p"
        self.only = 5
        self.also = "a"


class Q(Base):
    def __init__(self):
        self.other = [1]


def use(d):
    x = d.only
    d.also = "set"
    return x, d.also


def show(d):
    try:
        print(use(d))
    except AttributeError as e:
        print("AttributeError", e)


q = Q()
show(P())
objects = [Q() for _ in range(5)]
for o in objects:
    show(o)
name = "on" + "ly"
objects[0].__dict__["only"] = 1
vars(objects[1])["only"] = 2
objects[2].__dict__.update(only=3)
objects[3].__dict__.update({name: 4})
for o in objects:
    show(o)
    print(o.other, sorted(o.__dict__))
