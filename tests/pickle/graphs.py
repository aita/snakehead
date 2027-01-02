# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Graphs of objects (tests/pickle_test.py): each stream of a file is read, written again, so that what is one object there is seen, then
every object is changed through its typed fields and it is written once more. A line for each: the two streams, or the exception."""
import pickle
import sys

import knots
from loosely import Free, Tag


def everything(x):
    """Each object of the classes that x reaches, once, in the order in which they are found"""
    seen = {}
    out = []
    todo = [x]
    while todo:
        x = todo.pop()
        kind = type(x)
        if kind in (int, str, float, bool, bytes, type(None)) or id(x) in seen:
            continue
        seen[id(x)] = x
        if kind is list or kind is tuple:
            todo.extend(x)
        elif kind is dict:
            todo.extend(x.keys())
            todo.extend(x.values())
        elif kind is Free:
            out.append(x)
            todo.extend([x.a, x.b, x.c])
        elif kind is not Tag and kind is not set and kind is not frozenset:
            out.append(x)
            todo.append(x.any if hasattr(x, "any") else x.of)
            if kind is knots.Cell:
                todo.extend([x.more, x.link, x.loose])
                todo.extend(x.kids)
            elif kind is knots.Card:
                todo.append(x.rest)
    return out


def changed(x):
    said = []
    for y in everything(x):
        if type(y) is not Free:
            y.xs.append(2)   # (dynamic code changes them too)
            said.append(knots.tell(y))
    return " ".join(said)


def main():
    with open(sys.argv[1], "rb") as f:
        data = f.read()
    at = 0
    n = 0
    while at < len(data):
        size = int.from_bytes(data[at:at + 4], "little")
        at += 4
        try:
            x = pickle.loads(data[at:at + size])
            again = pickle.dumps(x, 2)
            if size > 20000:   # (a great one: how many bytes)
                said = "= %d" % len(again)
            else:
                said = "= " + again.hex()
                said += " " + changed(x)
                said += " " + pickle.dumps(x, 2).hex()
        except Exception as e:
            said = "! %s: %s" % (type(e).__name__, e)
        print(n, said)
        at += size
        n += 1


if __name__ == "__main__":
    main()
