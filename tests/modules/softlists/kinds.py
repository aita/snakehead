# snakehead: mode=python
# What a list of python mode is to typed code: a list[T] where every value that it ever held is a T (docs/design/list-item-types.md, 3).
# CPython takes every one: what the rules say is written beside each
import copy
import json
import klib as k
import sys
OURS = sys.implementation.name != "cpython"
def t(what, f, xs, want):
    """want: whether f takes xs by the rules (CPython always does)"""
    try:
        f(xs)
        got = True
    except TypeError as e:
        got = False
        if want:
            print(e)
    print(what, got if OURS else want, want)
a = json.loads("[]")
t("empty int", k.size, a, True); t("empty str", k.strs, a, True)
a.append(1)
t("int", k.size, a, True); t("int as str", k.strs, a, False)
a.pop()
t("popped", k.strs, a, False); t("popped int", k.size, a, True)
b = [1, 2]; b.append("a"); b.pop()
t("had a str", k.size, b, False); t("int | str", k.either, b, True)
t("copy", k.size, list(b), True); t("slice", k.size, b[:], True); t("copy.copy", k.size, copy.copy(b), True); t("sorted", k.size, sorted(b), True); t("+", k.size, b + [3], True)
c = [1]; c[0] = "a"; c[0] = 1
t("set", k.size, c, False)
c = [1, 2]; c.insert(0, None); del c[0]
t("None", k.size, c, False); t("maybe", k.maybe, c, True)
for name, go in [("clear", lambda x: x.clear()), ("del", lambda x: x.__delitem__(0)), ("remove", lambda x: x.remove("s")), ("slice", lambda x: x.__setitem__(slice(0, 1), [5])),
                 ("pop0", lambda x: x.pop(0)), ("reverse", lambda x: (x.reverse(), x.pop())), ("step", lambda x: x.__delitem__(slice(None, None, 2)))]:
    x = ["s", 1, 2]
    go(x)
    t(name, k.size, x, False)
    x = ["s", 1, 2]; k_ = k.either(x)
    go(x)
    t(name + " taken", k.size, x, False)
    t(name + " taken2", k.either, x, True)
d = [k.Circle(1), k.Circle(2)]
t("circles", k.circles, d, True); t("shapes", k.shapes, d, True); t("circles", k.circles, d, True)
k.turn(d)
t("after a change", k.circles, d, False); t("shapes", k.shapes, d, True)
d = [k.Circle(1), k.Square(1)]; d.pop()
t("had a square", k.circles, d, False); t("shapes", k.shapes, d, True)
e = [True]
t("bool", k.bools, e, True); t("bool as int", k.size, e, False)
e = [1, True]; t("mixed", k.size, e, False)
f = [1, None]
t("maybe", k.maybe, f, True); t("maybe int", k.size, f, False)
g = [1]
k.maybes(g); print(g)
t("maybes", k.size, g, False)
g.append("a"); print(g)
h = [(1, "a")]
t("pairs", k.pairs, h, True); h.append((1, 2)); h.pop(); t("pairs", k.pairs, h, False)
h = [(1, "a")]; h.append(("b", "c")); h.pop(); t("pairs", k.pairs, h, False)
r = [[1], [2, 3]]
t("rows", k.rows, r, True)
r = [[1], ["a"]]; r[1].pop()
t("rows", k.rows, r, False)
m = [1, 2]
h = k.KeepMaybe(m); print(h.xs is m, id(h.xs) == id(m), m)
m.append(None); print(h.xs)
t("kept maybe", k.size, m, False)
try:
    m.append("x"); print("x" if not OURS else "TAKEN")
except TypeError as e: print("x")
