# error: 12:7: __wrapped__ of a function under functools.wraps() is not supported in dynamic code
# SPDX-License-Identifier: MIT
# snakehead: dynamic
import functools
def log(f):
    @functools.wraps(f)
    def inner(*a, **k):
        "inner doc"
        return f(*a, **k)
    return inner
def raw(x): return x
print(log(raw).__wrapped__)
