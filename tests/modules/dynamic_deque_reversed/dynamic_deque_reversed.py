# snakehead: mode=python
# SPDX-License-Identifier: MIT
"""reversed() of a deque changed in the loop: it ends before it looks at the deque's state; a deque forwards does not."""

from collections import deque


def ends(d, x, backwards):
    seen = []
    try:
        for y in reversed(d) if backwards else d:
            seen.append(y)
            if len(seen) == 2:
                d.append(x)
    except RuntimeError as e:
        seen.append(str(e))
    return seen, d


for given in ([1, "a"], [None, 2.5], [1, 2, "three"]):
    for way in (True, False):
        print(ends(deque(given), given[0], way))
