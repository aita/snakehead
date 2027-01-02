# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""setattr() with a computed name, and an object of the program for parse_args(): the standard library is compiled for it."""

import argparse
import difflib


class N:
    pass


def put(o, n):
    setattr(o, n, 1)


p = argparse.ArgumentParser()
p.add_argument("--x", type=int)
n = N()
p.parse_args(["--x", "3"], n)
print(n.x)
put(n, "y")
print(n.y, list(difflib.unified_diff(["a"], ["b"]))[2:], list(difflib.ndiff(["a\n"], ["b\n"])))
