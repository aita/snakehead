# SPDX-License-Identifier: MIT
"""itertools' functions of iterables whose items are of several types."""
import itertools
from itertools import groupby, product, zip_longest


def main():
    for a, b in itertools.product([1, 2], ["x", "y"]):
        print(a + 1, b + "!")
    print(list(product("ab", range(2), (1.5, 2.5))))
    print(list(product([1], "a", [2.5], [True, False])))
    for x, y in zip_longest([1, 2], ["a"]):
        print(x, y)
    for n, g in groupby(["a", "b", "cc", "dd", "e"], key=lambda w: len(w)):
        print(n, list(g))
    for even, h in groupby([1, 2, 4, 5], lambda n: n % 2 == 0):
        print(even, list(h))
    print([(k, len(list(v))) for k, v in groupby([1, 1, 2])])
    print(list(product([1, 2], repeat=2)), list(product([1], [2])), list(zip_longest([1], [2, 3], fillvalue=0)))
    for i, (p, q) in enumerate(product(["k"], [3, 4])):
        print(i, p * q)


main()
