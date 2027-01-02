# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What pickle.loads() makes of each stream of a file: tests/pickle_test.py runs it under CPython and Snakehead.

The file holds each stream after its length, four bytes. A line for each: the value (or how long its text is, and a sum of
it), or the exception and its message.
"""
import pickle
import sys


def outcome(stream):
    try:
        x = pickle.loads(stream)
    except Exception as e:
        return "%s: %s" % (type(e).__name__, e)
    try:
        text = repr(x)
    except RecursionError:
        return "deep %s" % type(x).__name__
    except ValueError as e:   # an int of more digits than sys.get_int_max_str_digits()
        return "ValueError of repr()"
    if "<class" in text and "{" in text:   # the order of classes in a set is that of their addresses
        text = "".join(sorted(text))
    if len(text) > 200:
        total = 0
        for c in text:
            total = (total * 31 + ord(c)) % 1000000007
        return "%s of %d characters, %d" % (type(x).__name__, len(text), total)
    return "%s %s" % (type(x).__name__, text)


def main():
    with open(sys.argv[1], "rb") as f:
        data = f.read()
    at = 0
    n = 0
    while at < len(data):
        size = int.from_bytes(data[at:at + 4], "little")
        at += 4
        print(n, ascii_of(outcome(data[at:at + size])))
        at += size
        n += 1


def ascii_of(text):
    return "".join([c if " " <= c <= "~" else "<%x>" % ord(c) for c in text])


main()
