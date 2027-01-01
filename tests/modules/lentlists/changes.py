# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Each way typed code changes a list[Any]: refused, and the list as it was, while other typed code holds a copy
of it (corpus_test.KNOWN_STDOUT)."""

import anylib


def go():
    refused = 0
    for k in range(15):
        xs = [1, 2, 3]
        print(k, anylib.change(k, xs), xs)
        xs = [1, 2, 3]
        held = anylib.Keeps(xs)
        try:
            anylib.change(k, xs)
        except TypeError:
            refused += 1
            if xs != [1, 2, 3] or held.items != [1, 2, 3]:
                print(k, "has changed", xs, held.items)
    print("refused:", refused)


go()
