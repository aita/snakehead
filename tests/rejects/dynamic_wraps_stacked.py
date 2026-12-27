# error: 13:23: __qualname__ of a function under functools.wraps() is not supported in dynamic code
# SPDX-License-Identifier: MIT
# snakehead: dynamic
import functools
def log(f):
    @functools.wraps(f)
    def inner(*a, **k):
        "inner doc"
        return f(*a, **k)
    return inner
def pr(f):
    @functools.wraps(f)
    def w(*a): return f.__qualname__, f(*a)
    return w
@pr
@log
def two(x): return x
print(two(1))
