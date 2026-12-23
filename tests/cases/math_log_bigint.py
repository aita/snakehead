# SPDX-License-Identifier: MIT
# math.log, log2 and log10 of ints no float holds, as mathmodule.c's loghelper computes them
import math
from collections.abc import Callable
from math import log10

for k in (1, 7, 2**53 + 1, 10**308, 2**1023, 2**1024 - 2**970, 2**1024 - 2**969, 2**1024 - 1, 2**1024, 10**309, 10**1000, 3**2000):
    print(math.log(k), math.log2(k), math.log10(k), math.log(k, 7), math.log(k, 2.5))
print(math.log2(8.0), math.log10(1000.0), math.log2(True))
for bad in (0, -5, -(10**400)):
    try:
        print(math.log(bad))
    except ValueError as e:
        print("log", e)
    try:
        print(math.log2(bad))
    except ValueError as e:
        print("log2", e)
    try:
        print(math.log10(bad))
    except ValueError as e:
        print("log10", e)
logs: list[Callable[[float], float]] = [math.log2, log10]
for f in logs:
    print(f(8.0), f(1000.0))
try:
    print(logs[0](-1.0))
except ValueError as e:
    print(e)
