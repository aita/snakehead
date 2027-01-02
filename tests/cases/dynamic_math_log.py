# SPDX-License-Identifier: MIT
# snakehead: mode=python
# math.log as a value of dynamic code: two arguments of any two kinds of number, and none for the base
import math


def show(f, *a):
    try:
        print(a, f(*a))
    except (TypeError, ValueError) as e:
        print(a, type(e).__name__)


def main():
    h, two, ten = [math.log, math.log2, math.log10]
    for args in ((8, 2), (8.0, 2), (8, 2.0), (8.0, 2.0), (1,), (1.0,), (10**400, 10), (True, 3), (3, 9),
                 (1, None), (), (1, 2, 3), (0,), ("8",), (8, "2"), (None,), ([1],)):
        show(h, *args)
    show(two, 8)
    show(two, 8.0)
    show(ten, 10**30)
    show(ten, "1")
    print(list(map(h, [1, 8], [2, 2])), h.__name__, h is [math.log][0])
    a, b = [9, 3.0]
    print(math.log(a, b), math.log(b, a), math.log(a, a), math.log(a))


main()
