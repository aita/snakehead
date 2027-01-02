# SPDX-License-Identifier: MIT
# snakehead: mode=python
# functools.wraps() copies a function's attributes, of its names and docstring those asked for
import functools, contextlib
def f():
    "doc"
f.known = 1; f.other = [2]
@functools.wraps(f)
def w(): pass
print(w.known, w.other is f.other, w.__name__, w.__doc__, w.__wrapped__ is f)
def g(): "g"
def h(): "h"
h.mine = 5
functools.update_wrapper(h, g); print(h.mine, h.__name__, h.__doc__)
def k(): "k"
functools.update_wrapper(k, g, assigned=("__doc__",)); print(k.__name__, k.__doc__, k.__wrapped__ is g)
class C:
    "C doc"
    x = 1
    def __call__(self): pass
@functools.wraps(C())
def z(): "zz"
print(z.__name__, z.__doc__)
class D:
    def __init__(self, f): functools.update_wrapper(self, f)
    def __call__(self): return 1
d = D(f); print(d.known, d.__name__, d.__doc__, d.__wrapped__ is f)
@functools.lru_cache
def c(): pass
c.attr = 1
print(c.attr)
@functools.cache
@functools.wraps(f)
def e(): pass
print(e.known, e.__name__)
