import across as api
from collections import OrderedDict, defaultdict, Counter, deque
d = {"a": 1, "b": 2}
xs = [1, 2, 1]
s = {1, 2}
api.keep(d); api.keep(xs); api.keep(s)
own = {"z": 0}
own.update(d)
print(own)
own.update([("q", 1)])
print(own, OrderedDict(d), defaultdict(int, d)["a"])
print("abc".translate({97: "x"}), end=" ")
tr = {97: "x", 98: None}
api.keep(tr)
print("abc".translate(tr))
o = [5]
o.extend(xs); o += xs; o[0:1] = xs
print(o, o + xs, xs + o, [*xs, *o], {*xs, *s}, s | {7}, {7} | s, {7} - s, s >= {1}, {1} <= s)
q = {7}; q |= s; q.update(xs); print(q, sorted(xs), xs == [1, 2, 1], [1, 2, 1] == xs, xs < [2], d == {"a": 1, "b": 2}, {"a": 1, "b": 2} == d, {1, 2} == s)
print(",".join(map(str, xs)), "%s %s" % (xs, d), "%(a)s" % d, f"{xs} {d}", str(xs), max(xs), min(d), sum(xs), any(xs), all(xs), list(enumerate(xs)), list(zip(xs, d)), dict.fromkeys(xs), list(filter(None, xs)))
class M:
    def __rmul__(self, o):
        api.keep(o)
        return NotImplemented
    def __radd__(self, o):
        api.keep(o)
        return NotImplemented
ys = [1, 2]
for op in (lambda: ys * M(), lambda: [3] + M(), lambda: {1: 2} | M()):
    try:
        print(op())
    except TypeError as e:
        print("TypeError", e)
print(ys, len(ys))
try:
    api.fail(3)
except api.ApiError as e:
    print(e.code, e.args, e)
    e.code = 7
    print(e.code)
    api.keep(e)
    print(api.code(e))
class E1:
    def __init__(self, xs): self.xs = xs
    def __eq__(self, o):
        self.xs.clear()
        return True
    def __hash__(self): return 1
a = []; a.extend([E1(a), 1, 2]); b = [1, 1, 2]
print(a == b, len(a))
