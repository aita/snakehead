# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""An exception class held in a variable, called with its arguments."""
class E2(Exception):
    pass
class E3(ValueError):
    def __str__(self): return "s"
class E4(E2):
    def __init__(self, a): super().__init__(a, 1)
class K(KeyError): pass
class O(OSError): pass
class G:
    err = E2
    def go(self): raise self.err("m", 2)
def mk(c, *a):
    e = c(*a)
    print(repr(e), str(e), e.args)
mk(E2); mk(E2, 1); mk(E3, 1, 2); mk(E4, 1); mk(K, "k"); mk(O, 2, "no")
mk(ValueError, 3)
try: G().go()
except E2 as e: print(e.args)
def r(c): raise c
try: r(E2)
except E2 as e: print(repr(e))
c = E3
try: c(x=1)
except TypeError as e: print(e)
