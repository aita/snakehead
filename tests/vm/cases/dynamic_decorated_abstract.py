# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""@abstractmethod and @property over a decorator of the program's, and a decorated method that an abstract class asked for."""
from abc import ABC, abstractmethod
import functools
def log(f):
    @functools.wraps(f)
    def w(*a, **k): print("call", f.__name__); return f(*a, **k)
    return w
class A(ABC):
    @abstractmethod
    def go(self): ...
    @property
    @log
    def size(self): return 3
class B(A):
    @log
    def go(self, n=1): return n
class C(A): pass
print(B().go(), B().go(5), B().size)
try: C()
except TypeError as e: print(e)
