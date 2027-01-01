# snakehead: mode=python
"""A deque held in names of any type: every method and operator, the errors, a class derived from it."""
from collections import deque
ds = [deque([1, 2, 3]), None, "a"]
d = ds[0]
def show(f, *a):
    try: r = f(*a)
    except Exception as e: r = type(e).__name__ + ": " + str(e)
    print(r)
show(lambda: d + deque([1])); show(lambda: d + [1]); show(lambda: d * 2); show(lambda: 2 * d); show(lambda: d < deque([1, 3])); show(lambda: d == [1, 2, 3]); show(lambda: d != deque([1, 2, 3]))
show(lambda: d["a"]); show(lambda: d[9]); show(lambda: d[-1]); show(deque, 5); show(deque, [1], -1); show(lambda: deque([1, 2], maxlen=1))
def ext(): d.extend(d); return d
show(ext); show(lambda: list(reversed(d))); show(lambda: d.insert(1, "x") or d); show(lambda: d.remove(9)); show(lambda: d.remove(2) or d); show(lambda: d.reverse() or d); show(lambda: d.rotate(-2) or d)
def mut():
    for x in d: d.append(x)
show(mut); show(lambda: deque().pop()); show(lambda: deque().popleft()); show(lambda: d.index(77)); show(lambda: repr(type(d))); show(lambda: (3 in d, "q" in d, len(d), bool(deque())))
a, *b = d
print(a, b, [*d], max(deque([3, 1])), sorted(deque("cab")), "".join(deque("xy")), dict(deque([(1, 2)])), set(deque([1])), tuple(d))
def m(x):
    match x:
        case [a, b]: return a, b
        case _: return "no"
print(m(deque([1, 2])), m(d))
class Hist(deque):
    def __init__(self, n): super().__init__([], n); self.k = 0
    def append(self, x): self.k += 1; super().append(x)
h = Hist(2)
for i in range(4): h.append(i)
print(h, h.k, isinstance(h, deque), h.maxlen)
import copy
c = copy.copy(d); c.append(1); e = copy.deepcopy(ds)
print(len(c) - len(d), e[0] == d, e[0] is d)
del d[0]; del d[-1]; d[0] = "z"; print(d, any(d), sum(deque([1, 2])), list(map(str, d)), list(zip(d, d))[0], list(enumerate(d))[0])
