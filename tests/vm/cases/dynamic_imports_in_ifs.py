# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Imports in an if that the version of Python decides, and in one that the program does."""
import sys
from sys import hexversion
PY3 = sys.version_info[0] == 3
if PY3:
    from math import ceil as up
else:
    from nowhere import up
if hexversion >= 0x30D00A2:
    from itertools import batched as b2
    def batched(x, n): return list(b2(x, n))
if not sys.hexversion > 1: import nothing_at_all
def g():
    if sys.version_info < (3,):
        import cPickle as p
    else:
        import json as p
    return p.dumps([1])
print(up(2.1), batched("abcde", 2), g())
import os
if os.environ.get("NO_SUCH_VARIABLE"):
    import textwrap
    def merge(*xs): return None
else:
    from heapq import merge
    from string import digits
print(list(merge([1, 3], [2])), digits)
