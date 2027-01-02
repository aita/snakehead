# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""__init_subclass__ of a class above one of several bases runs for the program's classes alone."""
class R:
    subs = []
    def __init_subclass__(cls, /, tag=None, **k):
        super().__init_subclass__(**k)
        R.subs.append((cls.__name__, tag, [b.__name__ for b in (R,) if issubclass(cls, b)]))
        cls.tag = tag
class A(R, tag="a"): pass
class B:
    x = 1
class D(B, A, tag="d"): pass
class E(D): pass
print(R.subs, D.tag, A.tag, E.tag, D().x)
class M2:
    def __init_subclass__(cls): print("M2", cls.__name__)
class N: pass
class G(N, M2): pass
class H(M2): pass
class J(N, H): pass
