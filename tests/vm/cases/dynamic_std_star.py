# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""from m import * of standard modules, whose functions take values of any type."""
from itertools import *
from collections import *
from functools import *
def f(x):
    return x
print(list(chain([1], "a")), Counter("aab"), deque([1, "a"]), reduce(lambda a, b: a + b, [1, 2]), list(islice(count(), 3)))
print(list(compress(f("abc"), [1, 0, 1])))
from string import *
from statistics import *
print(Template("$a").substitute(a=f(1)), mean([1, f(2)]), median([1, 2]), [k for k, g in groupby(f("aab"))])
