# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The names of members that only our Random has, in every form that reads one by its text."""

import random


class R(random.Random):
    pass


class P:
    def __init__(self):
        self._state = 1


def store(xs, name, v):
    for x in xs:
        setattr(x, name, v)


r = R(1)
try:
    print(r._state)
except AttributeError as e:
    print(e)
print(hasattr(r, "_state"), getattr(r, "_state", None))
store([r, P()], "_sta" + "te", 5)
print(
    r._state,
    hasattr(r, "_state"),
    getattr(r, "_state"),
    f"{r._state}",
    "{0._state}".format(r),
)
r._state += 1
print(r._state)
try:
    r._randbelow_x(3)
except AttributeError as e:
    print(e)
store([r, P()], "_sta" + "te", lambda: 7)
print(r._state())
print("_state$own", len("_state$own"))
