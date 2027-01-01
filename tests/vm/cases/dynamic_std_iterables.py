# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""An iterable of dynamic code given to a typed standard function that takes an Iterable[T]."""
import fnmatch
import math


def main():
    for xs in (["a.py"], ("a.py",), {"a.py": 1}, iter(["a.py"])):
        try:
            print(fnmatch.filter(xs, "*.py"))
        except Exception as e:
            print(type(e).__name__, e)


def g(n):
    for i in range(n):
        yield i / 10


def more(xs):
    print(math.fsum(xs), math.fsum([1, 2.5]), math.fsum(g(11)))
    try:
        fnmatch.filter(xs, "*")
    except TypeError:
        print("TypeError")


main()
more([0.1] * 10)
