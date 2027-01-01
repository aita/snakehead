# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""range.index() of what the range has not, by the type of it, and a range read past 64 bits."""


def index(r, x):
    try:
        return r.index(x)
    except ValueError as e:
        return str(e)


for x in (3, 9, 2**70, True, 2.0, 7.5, "a", None):
    print(index(range(1, 5), x), range(1, 5).count(x))
for k in (2**70, -(2**70)):
    try:
        print(range(5)[k])
    except IndexError as e:
        print(e)
