# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A list filled by a loop over itself: it is not made with the room for its own items."""


def none():
    g = []
    for x in g:
        g.append(x + 1)
    return g


def again():
    g = [1]
    g = []
    for x in g:
        g.append(x)
    return g


print(none(), again())
