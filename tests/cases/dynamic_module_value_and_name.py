# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A module as a value beside what gives a class's or a function's module: two helpers of the compiler's
import json
import math


class K:
    pass


def f(x): return x


def names(x): return x.__module__


for m in (math, json): print(m.__name__)
print(names(K), names(f), names(K()), getattr(math, "sqrt")(9))
