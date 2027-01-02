# snakehead: mode=python
# Lists in lists that typed code is given: the same ones, which are lists of any values again when the call is over
import nlib as k
import sys
OURS = sys.implementation.name != "cpython"
def refused(xs, x):
    try:
        xs.append(x)
    except TypeError:
        return "refused"
    xs.pop()
    return "refused" if not OURS else "TAKEN"
a = [1]; g = [a, [2, 3], a]
print(k.rows(g), g, g[0] is a)
a.append("x"); a.pop()
a = [1]; g = [a, [2, 3], a]
k.add(g); print(g, a, g[0] is a, g[2] is a)
a.append("x"); print(g); g[1].append(None); print(g); g.append("s"); print(g)
a = [1]; g = [a, [2, 3], a]
print(k.each(g, lambda: [print(refused(a, "a"), refused(g, 1), refused(g[1], None))]), g)
a.append("x"); g[1].append(2.5); g.append(1); print(g)
a = [1]; g = [a]; p = [(a, "x"), ([], "y")]
k.pairs(p); print(p, a, g)
a.append("z"); print(p)
a = [1]; g = [a]
h = k.Keep(g); print(h.xs is g, h.xs[0] is a, refused(a, "s"), refused(g, 1)); a.append(5); print(h.xs)
a = [1]; d = [[a], [[]]]
k.deep(d); print(d, a); a.append("q"); d[0].append(3); print(d)
a = [1]; d = [[a]]
def cb():
    return print(k.each([a], lambda: refused(a, "s")), refused(a, "s"))
print(k.each([a, a], lambda: [cb()])); a.append("free"); print(a)
a = [1]
k.add([a, [3]]); print(a)
k.pairs([(a, "z")]); print(a)
a.append("t"); print(a)
