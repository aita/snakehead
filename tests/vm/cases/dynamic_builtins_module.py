# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""import builtins: its names, beside the module's own of the same names."""
import builtins
import builtins as b
from builtins import print as show, len
def print(*a): show("<", *a, ">")
def sorted(x): return builtins.sorted(x, reverse=True)
class C:
    def abs(self, x): return builtins.abs(x)
    def max(self, *a: builtins.int) -> builtins.int: return builtins.max(a)
print(len([1]), sorted([1, 3, 2]), C().abs(-3), C().max(1, 5))
builtins.print("plain", hasattr(builtins, "unicode"), hasattr(b, "str"), getattr(builtins, "unicode", 7), getattr(b, "range")(3), isinstance(3, b.int))
try: builtins.sentinel("x")
except AttributeError as e: print("no", e)
def f():
    from builtins import nothing as k
    return k
try: f()
except ImportError as e: print("no", e)
