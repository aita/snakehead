# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Dynamic code that reads objects of typed classes by name (class_attributes_by_name.py runs it, in the
# VM only: C++ does not run such a read of a typed class yet).
def rd(o):
    return o.v


def info(o):
    print(hasattr(o, "v"), getattr(o, "v", "dflt"), o.v)
    print(hasattr(o, "n"), getattr(o, "n", "dflt"), o.n)
    print(hasattr(o, "xs"), o.xs, hasattr(o, "zz"), getattr(o, "zz", 5))
    print(o.name, o.f, getattr(o, "f", 0.0))


def put(o, k):
    o.v = k
