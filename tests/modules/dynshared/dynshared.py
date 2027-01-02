# SPDX-License-Identifier: MIT
# Two dynamic modules that change the same lists and objects, from either side.
# snakehead: mode=python
import dynlib

for l in [dynlib.shared, "s"]:
    if not isinstance(l, str):
        l.append(2)
print(dynlib.shared)


def fill(l):
    l.append("f")


fill(dynlib.shared)
print(dynlib.shared, dynlib.get())


def grow(o):
    o.xs.append(5)
    o.count = "many"


for o in [dynlib.t, None]:
    if o is not None:
        grow(o)
print(dynlib.t.xs, dynlib.t.count)
