# SPDX-License-Identifier: MIT
# hasattr() of a module is answered when compiling.
import math
import os
import os.path
import sys
import time
import names_of
import names_of as q

print(hasattr(math, "sqrt"), hasattr(math, "nothing"), hasattr(sys, "exit"), hasattr(sys, "nothing"), hasattr(os, "fork"), hasattr(os.path, "join"))
print(hasattr(names_of, "there"), hasattr(names_of, "gone"), hasattr(q, "func"), hasattr(q, "K"), hasattr(q, "typed"), hasattr(names_of, "math"), hasattr(names_of, "p"))
print(hasattr(names_of, "__name__"), hasattr(time, "ticks_ms"), hasattr(math, "__name__"))
if hasattr(time, "ticks_ms"):
    print("no")
else:
    print("yes")


def own(hasattr: str) -> int:
    return len(hasattr)


print(own("math"))
