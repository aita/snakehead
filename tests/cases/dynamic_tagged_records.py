# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Records in lists, told apart by a constant in them or read by their places: what each item holds is one type where it is read,
and the values are still CPython's where it is not."""
import sys
def ops(n):
    out = [("bg", 1.5)]
    for i in range(n):
        if i % 3 == 0:
            out.append(("line", i, i + 1, "red"))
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
        elif op[0] in ("box", "bax"):
            print(box(op[1], op[2]))
        else:
            z = op[1]
            print(k, z)
def one(op):
    k = op[0]
    if k != "line":
        return len(op)
    return op[1] + op[2]
x = 3
if len(sys.argv) > 5:
    x = "a"
draw(ops(7))
print(one(("line", 1, 2)), one(("text", "a", "b")), x)
def mixed(n):
    vis = []
    for i in range(n):
        if i % 2:
            vis.append((i * 0.5, 0, [1, 2, i], 1.5))
        else:
            vis.append((i * 1.5, 3, "s%d" % i, 2.5))
    vis.append((9.5, -1, None, 0.5))
    vis.sort(key=lambda e: -e[0])
    r = []
    for depth, kind, t, z in vis:
        if kind == 0:
            r.append(t[2] + 1)
            continue
        if 3 == kind:
            u = t.upper()
            print(u, depth + z)
        else:
            print(t, depth)
    return r
print(mixed(5))


# (a method of a list as a value is not a number of its list; an operator between a union's kinds that has none raises)
def both(xs, ys):
    put = xs.append
    put(1)
    return put == xs.append, put == ys.append


def folded(xs):
    s = 0
    for x in xs:
        s ^= x
    return s


print(both([], []))
print(folded([1, 2, 7]))
for bad in ([1, 2.5], [1, "a"]):
    try:
        print(folded(bad))
    except TypeError as e:
        print(e)
