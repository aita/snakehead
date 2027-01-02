# SPDX-License-Identifier: MIT
"""A value that is not what the hint of a module in python mode says: a TypeError where typed code gets it (CPython goes on)."""
import wrong


def attempt(what: int) -> str:
    try:
        if what == 0:
            return str(wrong.number(0) + 1)
        if what == 1:
            return wrong.text(None)
        if what == 2:
            return str(wrong.Held().n + 1)
        return str(wrong.VALUE + 1)
    except TypeError as e:
        return "TypeError: " + str(e)


for k in range(4):
    print(attempt(k))
wrong.number(0)   # (no one takes it)
print("end")
