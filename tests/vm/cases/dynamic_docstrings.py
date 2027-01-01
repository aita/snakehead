# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""module doc
    second"""
import argparse
def f():
    """doc of f

        more
      less
    """
def nodoc(): pass
class C:
    """doc of C"""
    def m(self): "doc of m"
    def n(self): return 1
class E: pass
print(__doc__, f.__doc__, C.__doc__, nodoc.__doc__)
p = argparse.ArgumentParser(prog="x", description=__doc__)
print(p.format_help())
cmds = [f, nodoc, C, C.m, C().m, C().n, C(), lambda: 1, E, E()]
for g in cmds: print(repr(g.__doc__))
print(getattr(cmds[0], "__doc__", None), (f.__doc__ or "").strip().splitlines()[0])
def outer():
    def inner(): "in doc"
    return inner
print(outer().__doc__)
