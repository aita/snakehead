# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""statistics of lists of floats alone: each gives a float, as CPython's does."""
import statistics
from statistics import stdev


def middle(xs):
    return statistics.mean(xs)


print(middle([1.0, 2.0]), stdev([1.0, 2.0, 4.0]), statistics.median([3.5, 1.0]))
