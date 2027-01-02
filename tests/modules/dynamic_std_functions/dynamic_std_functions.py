# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A standard module's functions of an Iterable[T] parameter, and overloaded ones, as values: called
# as by name, with any iterable
# (in a directory of its own: CPython's statistics imports numbers, which tests/cases/numbers.py shadows)
import math
import statistics
from statistics import geometric_mean


def apply(f, *a, **k):
    try:
        print(f(*a, **k))
    except (TypeError, ValueError) as e:
        print(type(e).__name__, "real" in str(e) or e)


def main():
    fs = [math.fsum, geometric_mean, math.floor, math.gcd, math.sqrt]
    for a in ([1.0, 2.0], [3, 1], (1, 2.5), {1: 2}, {4}, range(4), [True], 3, None):
        apply(fs[0], a)
        apply(fs[1], a)
    apply(fs[0], (x for x in [1, 2]))
    apply(fs[1], iter([2.5]))
    apply(fs[1], data=[4])
    apply(fs[1])
    apply(fs[2], 2.5)
    print(fs[3](4, 6), fs[4](4), fs[0] is math.fsum, fs[0] == math.fsum, {statistics.geometric_mean: 1}[fs[1]])
    print(list(map(math.floor, [1.5, 2.5])), list(map(math.fsum, [[1], [2, 3]])), fs[1].__name__)


main()
