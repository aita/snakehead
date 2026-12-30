# SPDX-License-Identifier: MIT
# hasattr() of a module decides a test when compiling: the branch that never runs may use what is not there.
import math
import sys
import time

limit = 7
if hasattr(time, "ticks_ms"):
    import nothing_here
    unit = time.TICKS
else:
    unit = "s"

if not hasattr(math, "tau"):
    def tau() -> float:
        return math.nope
else:
    def tau() -> float:
        return math.tau


def gen(n: int) -> list[int]:
    out: list[int] = []
    for i in range(n):
        if hasattr(time, "ticks_ms") and n > 1 or i == 2:
            out.append(i)
        elif n > 0 and hasattr(math, "pi") and not hasattr(math, "nope"):
            out.append(-i)
        else:
            out.append(100)
    return out


def shadow() -> int:
    if hasattr(math, "nope"):
        limit = 3
    return 1


print(unit, round(tau(), 3), gen(4), shadow(), limit)

def now() -> int:
    if hasattr(time, "ticks_ms"):
        return time.ticks_ms()
    return 5


def b() -> int:
    return time.ticks_ms() if hasattr(time, "ticks_ms") else 6


print(now(), b())
if not hasattr(time, "ticks_ms"):
    print("none")
else:
    print(time.ticks_ms())
if hasattr(sys, "implementation2") and sys.implementation2:
    print("x")
