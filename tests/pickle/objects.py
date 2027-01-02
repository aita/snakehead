# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What pickle.loads() makes of each stream of a file whose objects are of shapes' classes: a line for each, the text of the
value, which the classes' own methods give, or the exception (tests/pickle_test.py).
"""
import pickle
import sys

import shapes


def text(x, depth):
    kind = type(x)
    if kind is list or kind is tuple:
        return "(" + " ".join([text(y, depth - 1) for y in x]) + ")" if depth > 0 else "..."
    if kind is dict:
        return "{" + " ".join([text(k, depth - 1) + ":" + text(v, depth - 1) for k, v in x.items()]) + "}" if depth > 0 else "..."
    if isinstance(x, shapes.Row):
        return "Row"
    if kind in (int, str, float, bool, bytes, type(None)):
        return repr(x)[:80]
    said = shapes.tell(x)
    return kind.__name__ + " " + said


def main():
    with open(sys.argv[1], "rb") as f:
        data = f.read()
    at = 0
    n = 0
    while at < len(data):
        size = int.from_bytes(data[at:at + 4], "little")
        at += 4
        try:
            said = "= " + text(pickle.loads(data[at:at + size]), 4)
        except Exception as e:
            said = "! %s: %s" % (type(e).__name__, e)
        print(n, "".join([c if " " <= c <= "~" else "<%x>" % ord(c) for c in said]))
        at += size
        n += 1


main()
