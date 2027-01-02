# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Lists that the flow of types gives another type than the function that takes them: what they hold says whether they go."""

import ulib


def go():
    xs = [ulib.Derived(), ulib.Derived()]
    g = ulib.Group(xs)
    xs.append(ulib.Derived())
    g.all.append(ulib.Base())
    print(g.names(), len(xs), xs is g.all)
    ys = [1.5]
    ys.append("a")
    ys.pop()
    ys = list(ys)
    f = ulib.Floats(ys)
    ys.append(2.5)
    print(f.all, ys)


go()
