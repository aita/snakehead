# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A name computed when the program runs may reach any attribute, and nothing but attributes.
class P:
    kind = "p"
    def __init__(self, x):
        self.x = x
        self.items = [x]
    def twice(self, n):
        return self.x * n
    def wide(self, a, b=2):
        return [a, b]
class Q(P):
    def twice(self, n):
        return n
def show(o, names):
    for n in names:
        print(n, getattr(o, n, None))
def call(o, n, *a):
    return getattr(o, n)(*a)
def fib(n):
    return n if n < 2 else fib(n - 1) + fib(n - 2)
p = P(3)
show(p, ["x", "items", "kind", "none"])
print(call(p, "twice", 2), call(p, "twice", "ab"), call(p, "wide", 1), call(Q(1), "twice", None))
getattr(p, "ite" + "ms").append("s")
print(p.items, fib(10))
