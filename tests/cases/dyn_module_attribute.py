# SPDX-License-Identifier: MIT
# snakehead: dynamic
# A name that a module does not have: AttributeError where it is read
import math
import os.path as path


def f(k):
    try:
        if k == 0:
            return math.nope(print("not run"))
        if k == 1:
            return math.nope.more
    except AttributeError as e:
        return str(e)


for k in range(3):
    print(f(k))
