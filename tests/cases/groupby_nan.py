# SPDX-License-Identifier: MIT
"""itertools.groupby() over a nan: CPython takes one object as equal to itself before it asks ==."""
import itertools



def sizes(xs: list[float]) -> list[int]:
    return [len(list(g)) for _, g in itertools.groupby(xs)]

nan = float("nan")
print(sizes([nan, nan]), sizes([1.0, nan, nan, 1.0, 1.0, nan]), sizes([nan]))
print([(k, list(g)) for k, g in itertools.groupby([1.5, nan, nan, 2.0], lambda x: x)])
print([len(list(g)) for _, g in itertools.groupby([(nan, 1), (nan, 1), (nan, 2)])])
print([k for k, _ in itertools.groupby([nan, nan, 2.0])])
