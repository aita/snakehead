# SPDX-License-Identifier: MIT
# snakehead: mode=python
# (never imports the module of the Enums)
from sub import mid
import sub.dyn1 as d1


def look():
    it = mid.make()
    m = it.mode
    return m, m is it.mode, it.flipped(), it.size + 1, d1.same(m), mid.modes(), d1.table()[m]


def put(it, m):
    it.mode = m
    return it.mode is m
