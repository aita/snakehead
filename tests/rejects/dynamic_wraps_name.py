# error: 13:7: __name__ of a function under functools.wraps() is not supported in dynamic code
# SPDX-License-Identifier: MIT
# snakehead: dynamic
import functools
def log(f):
    @functools.wraps(f)
    def inner(*a, **k):
        "inner doc"
        return f(*a, **k)
    return inner
@log
def plain(x): return x
print(plain.__name__)
