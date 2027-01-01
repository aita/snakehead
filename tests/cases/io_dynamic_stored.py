# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A file without a name is closed when the call ends, also where the program stores the names of a file's methods."""
import os
import tempfile


class Out:
    def __init__(self, s):
        self.write = s.append
        self.read = s.pop
        self.close = 3


def write(p, text):
    return open(p, "w").write(text)


def put(o, n):
    setattr(o, n, 1)


with tempfile.TemporaryDirectory() as d:
    p = os.path.join(d, "t.txt")
    print(write(p, "one\ntwo\n"), os.path.getsize(p))
    print(open(p).read(), open(p).readlines())
    o = Out([4, 5])
    o.write(6)
    put(o, "size")
    print(o.read(), o.size, o.close)
