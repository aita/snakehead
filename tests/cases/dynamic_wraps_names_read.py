# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Under functools.wraps(), the names that are right are read as before.
import functools
def log(f):
    @functools.wraps(f)
    def inner(*a, **k):
        "inner doc"
        return f(*a, **k)
    return inner
class C: pass
def pr(f):
    @functools.wraps(f)
    def w(*a): return f.__name__, f(*a)
    return w
@pr
def one(x): return x
print(one(1), C.__name__, type(one(2)).__name__, log.__name__, [c.__name__ for c in (C, int)])
