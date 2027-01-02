# snakehead: mode=python
"""A function with a default held in a variable, whose body calls one that is defined after it."""
def a(x, f=[]):
    return inner(x, f)
def inner(o, f): return o
print(a(1), a("a"))
class C:
    def m(self, x, seen={}): seen[x] = 1; return helper(seen)
c = C()
def helper(s): return len(s)
print(c.m(1), c.m("a"), C().m(2))
def g(x, *, f=dict):
    if x is None: raise TypeError("x")
    return deep(x, f)
def deep(o, f):
    if isinstance(o, list): return [deep(v, f) for v in o]
    if isinstance(o, dict): return {deep(k, f): deep(v, f) for k, v in o.items()}
    return o
print(g([1, {"a": "b"}]), g("a"))
