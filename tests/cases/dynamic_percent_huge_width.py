# SPDX-License-Identifier: MIT
# snakehead: mode=python
# "%*d" of dynamic code with a width that no memory holds: a MemoryError, as CPython's.
def shown(w, x, conv):
    try:
        return repr(("%*" + conv) % (w, x))
    except MemoryError:
        return "MemoryError"


for w in [5, -5, 0, 2**61, 2**62, 2**63 - 1, -(2**62)]:
    print(w, shown(w, 7, "d"), shown(w, "é", "s"), shown(w, 7, "x"))
