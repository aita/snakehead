# SPDX-License-Identifier: MIT
# snakehead: mode=python
# holds: draw op = tuple
# holds: line a = int
# holds: line c = str
# holds: text t = str
# holds: text s = float
# holds: box p = list
# holds: box q = tuple
# holds: read_head magic = int
# holds: read_head size = float
# holds: read_head name = bytes
# holds: second v = str
# holds: rest_of tail = tuple
# holds: rest_of x = int
# holds: fill put = builtin_function_or_method
# holds: lines f = ~TextIOWrapper
# holds: lines row = str
# Records: tuples told apart by a constant in them, lists whose items are read by their places, what struct gives by its
# format, and objects of a standard module.
import os
import struct
import tempfile


def ops(n):
    out = [("line", 0, 1, "red")]
    for i in range(n):
        if i % 3 == 0:
            out.append(("line", i, i + 1, "blue"))
        elif i % 3 == 1:
            out.append(("text", "t%d" % i, i * 0.5))
        else:
            out.append(("box", [i, i], (i, b"x")))
    return out


def line(a, b, c):
    return a + b * 2, c


def text(t, s):
    return t.upper(), s * 2


def box(p, q):
    p.append(q[0])
    return p, q[1]


def draw(xs):
    for op in xs:
        k = op[0]
        if k == "line":
            print(line(op[1], op[2], op[3]))
        elif "text" == k:
            print(text(op[1], op[2]))
        else:
            print(box(op[1], op[2]))


def read_head(data):
    magic, size = struct.unpack_from("<Hd", data, 0)
    name = struct.unpack("<8s", data[10:18])[0]
    return magic, size, name


def second():
    r = [1, "a", None]
    r[0] = 2
    v = r[1]
    return v


def rest_of(t):
    tail = t[1:]
    s = 0
    for x in tail:
        s += x
    return tail, s


def fill(n):
    out = []
    put = out.append
    for i in range(n):
        put(i)
    return out


def lines(path):
    got = []
    with open(path) as f:
        for row in f:
            got.append(row.strip())
    return got


draw(ops(7))
print(read_head(struct.pack("<Hd8s", 7, 2.5, b"name")))
print(second(), rest_of((1, 2, 3)), fill(4))
fd, where = tempfile.mkstemp()
os.close(fd)
with open(where, "w") as f:
    f.write("a\nb\n")
print(lines(where))
os.unlink(where)
