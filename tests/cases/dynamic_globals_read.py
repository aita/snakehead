# snakehead: mode=python
"""globals()[name], globals().get(name) and `name in globals()` of a name that only the run knows."""

import sys

EMPTY = ({}, 20)
SMALL = ({"a": 1}, 10)
CASES = ["EMPTY", "SMALL"]


def double(x):
    return 2 * x


class Shape:
    sides = 4


def run(cases):
    out = []
    for case in cases:
        obj, count = globals()[case]
        out.append((obj, range(count)))
    return out


def ask(name):
    try:
        return globals()[name]
    except KeyError as e:
        return "KeyError", e.args


print(run(CASES), run("EMPTY SMALL".split()))
print(ask("double")(4), ask("Shape").sides, ask("nothing"), ask("later"))
later = 5
print(ask("later"), globals().get("later"), globals().get("missing"), globals().get("missing", 3))
for name in ["later", "missing", "EMPTY"]:
    print(name in globals(), name not in globals())
SMALL = 3
print(ask("SMALL"), sys.maxsize > 0)
