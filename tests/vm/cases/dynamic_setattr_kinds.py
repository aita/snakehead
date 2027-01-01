# SPDX-License-Identifier: MIT
# snakehead: mode=python
import os
# A __setattr__ with observers, of an exception, with __slots__ and by __dict__
class Meta: pass
class Obs:
    def __init__(self):
        self._watch = {}
        self.value = 1
    def on(self, n, f): self._watch.setdefault(n, []).append(f)
    def __setattr__(self, n, v):
        old = getattr(self, n, None)
        super().__setattr__(n, v)
        for f in getattr(self, "_watch", {}).get(n, []): f(n, old, v)
o = Obs(); o.on("value", lambda n, a, b: print(n, a, "->", b)); o.value = 2; o.value += 1
with open(os.devnull) as o.f: pass
print(o.f.closed)
class E(Exception):
    def __setattr__(self, n, v):
        super().__setattr__(n, v if n != "code" else v * 2)
e = E("m"); e.code = 2; print(e.code, e.args, e)
class S:
    __slots__ = ["a", "__dict__"]
    def __setattr__(self, n, v): super().__setattr__(n, v)
s = S(); s.a = 1; s.b = 2; print(s.a, s.b)
class T:
    x: int = 0
    def __setattr__(self, name, value):
        if name not in self.__class__.__dict__ and name != "y": raise AttributeError(name)
        self.__dict__[name] = value
t = T(); t.x = 1; t.y = 2; print(t.x, t.y, T.x)
try: t.q = 1
except AttributeError as e: print(repr(e))
print("__setattr__" in T.__dict__, hasattr(T, "__setattr__"))
try: t.z.w = 1
except AttributeError as e: print(e)
