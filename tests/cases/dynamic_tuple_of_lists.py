# snakehead: mode=python
# Lists and dicts written in a tuple, `n, q = 1, [1, 2]` among them, take values of other types afterwards.
def a(s):
    q = [[1, 2], [3]]
    q[0].append(s)
    return q
def b(s):
    n, q = 1, [[1, 2], [3]]
    q[0].append(s)
    return q
def c(s):
    n, q = 1, ([1, 2], [(1, 2)])
    q[0].append(s)
    q[1].append(s)
    return q
def d(s):
    n, q = 1, {"a": [1]}
    q["a"].append(s)
    q["b"] = s
    return q
def e(s):
    q = {"a": [(1, 2)]}, {1}
    q[0]["a"].append(s)
    q[1].add(s)
    return q[0], len(q[1]), s in q[1]
def f(s):
    n, q = 1, [1, 2]
    q.append(s)
    return q
def g(s):
    q = [1, {"a": [(1, 2)]}]
    q[1]["a"].append(s)
    return q
def h(s):
    n, q = (1, [(1, 2)]), [([1], 2)]
    n[1].append(s)
    q[0][0].append(s)
    return n, q
def i(s):
    n = (1, [(1, 2)]) if s else (2, [(3, 4)])
    n[1].append(s)
    return n
for w in (a, b, c, d, e, f, g, h, i):
    for v in ("s", 2.5, (1, 2, 3)):
        try:
            print(w(v))
        except TypeError as x:
            print(w.__name__, x)
