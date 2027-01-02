# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What a function called while the module's top still runs reads: a variable that has no value yet is a NameError.


def apply(f, *a):
    return f(*a)


def g():
    return LATER


class K:
    def __init__(self, x):
        self.x = x

    def __add__(self, o):
        return ADDED

    def __repr__(self):
        return "K" + str(SHOWN)


def tried(f, *a):
    try:
        print(apply(f, *a))
    except NameError as e:
        print("NameError", e)


tried(g)
tried(lambda: GIVEN)
k = K(1)
tried(lambda a: a + a, k)
tried(repr, k)
fs = {"g": g}
tried(fs["g"])
tried(getattr(k, "__add__"), 1)
LATER = 1
ADDED = 3
SHOWN = 4
GIVEN = 6
tried(g)
tried(lambda a: a + a, k)
tried(repr, k)
