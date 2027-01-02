# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A descriptor read from a class that a variable holds
class T:
    def __get__(self, o, c=None): return ("got", o is None, c.__name__)
class C:
    x = T()
def f(cls): return cls.x
try: print(f(C))
except Exception as e: print(type(e), e)
class E(C): pass
print(f(E), getattr(C, "x"), hasattr(C, "x"))
class S:
    def __set__(self, o, v): print("set", v)
class F:
    y = S()
print(type(getattr(F, "y")).__name__)
for c in (E, C): print(c.x)
