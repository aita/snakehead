# SPDX-License-Identifier: MIT
# snakehead: mode=python
# getattr() is the builtin only where nothing nearer binds the name.
class O:
    x = 1
    def __init__(self): self.a = 5
def f(o, name, getattr): return getattr(o, name)
print(f(O(), "a", lambda o, n: (n, 0)))
def g(o, name):
    def getattr(o, n): return "inner " + n
    return getattr(o, name)
print(g(O(), "a"))
def h(o, name): return getattr(o, name)
print(h(O(), "a"), h(O(), "x"))
def k(o, name): return [getattr(o, name) for getattr in (lambda o, n: n,)]
print(k(O(), "a"))
