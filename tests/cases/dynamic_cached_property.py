# snakehead: mode=python
"""functools.cached_property in dynamic code."""
def g(n):
    r = 1
    for i in range(2, n + 1): r *= i
    return r
import functools
class A:
    n = 0
    def __init__(self, x): self.x = x
    @functools.cached_property
    def v(self):
        A.n += 1; return [self.x, A.n]
a = A("q"); print(a.v, a.v is a.v, a.v, A.n); b = A(2); print(b.v)
a.v = 5; print(a.v, a.__dict__["v"])
