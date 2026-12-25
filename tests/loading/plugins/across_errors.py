import across as api
xs, d = [1, 2], {"a": 1}
e = ValueError(xs, d, (3, [4]))
api.keep(e)
k = api.KEPT[0]
print(k is e, k.args, k.args[0] is xs, xs, d)
print(api.show(e), api.ret(e.args), api.ret(e).args[0])
ys = [1, 2, 3]
ys.append(4)
print(ys, len(ys), ys[1:], sorted(ys, reverse=True), sum(ys))
def g():
    yield 1
    return [7, 8]
def h():
    r = yield from g()
    return r
api.keep(g())
try:
    it = api.KEPT[-1]
    next(it); next(it)
except StopIteration as s:
    print(s.value, s.args)
    api.keep(s)
    print(api.KEPT[-1].value)
zs = [5, 6]
zs.append(1)
print(zs, zs[0], zs.pop(), zs + [3])
def boom(x):
    raise KeyError([x, {"q": x}])
try:
    api.ret(boom)(1)
except KeyError as q:
    print(q.args, repr(q), q.args[0][1]["q"])
def lst(x):
    raise ValueError([x])
print(api.call(lst))
qs = [1]
qs.append(2); print(qs, len(qs), qs[-1])
e2 = ValueError([1], 2)
e2.args = ([5], 3)
print(api.ret(e2).args, e2)
try:
    api.raises([1, 2])
except ValueError as e3:
    print(e3.args, e3.args[0][0], len(e3.args[0]))
print(api.ret(ValueError([1, 2], {"a": 1})))
def several(x):
    raise ValueError({"a": x}, {1}, (1, [2]), frozenset([3]))
def one(x):
    raise ValueError({"a": [x]})
def key(x):
    raise ValueError(KeyError({"a": [x]}))
for f in (several, one, key):
    print(api.call(f))
