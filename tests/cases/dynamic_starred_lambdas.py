# snakehead: mode=python
# Lambdas with *args, **kwargs and parameters by keyword alone.
f = lambda *a: a
g = lambda x, *a, k=2, **kw: (x, a, k, sorted(kw.items()))
print(f(1, 2), g(1), g(1, 2, 3, k=4, z=5), (lambda **k: k)(a=1), f.__name__)
def mk(n):
    h = lambda *a: sum(a) + n
    n += 1
    return h
print(mk(1)(1, 2), sorted([3, 1], key=lambda *a: -a[0]))
fs = []
for i in range(3): fs.append(lambda *a: (i, a))
print([q(0) for q in fs])
d = {"a": lambda *a, **k: len(a) + len(k), "b": lambda x: x}
print(d["a"](1, 2, z=3), d["b"](5))
if (lambda *a: a)(): print("no")
else: print("empty")
i = 0
while (lambda *a: i < 2)(): i += 1
print(i)
class C:
    def m(self, *a): return (lambda *b: (self.n, a, b))(9)
    n = 4
print(C().m(7))
def dflt(cb=lambda *a: "d%d" % len(a)): return cb(1, 2)
print(dflt())
