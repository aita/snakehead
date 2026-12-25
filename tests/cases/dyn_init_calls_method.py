# SPDX-License-Identifier: MIT
# snakehead: dynamic
# An __init__ that calls a method before it has assigned each field: only a read of one that is not there raises
import os

class Store:
    def __init__(self, name):
        self.root = self._place(name)
        self.parts = {}
        self._scan()
        self.count = len(self.parts)

    def _place(self, name):
        return os.path.join("root", name)

    def _scan(self):
        for k in ("A", "B"):
            self.parts[k] = self.root + k

class Sheets:
    def __init__(self, store, early=False):
        self.store = store
        self.names = []
        if early:
            self.get("A")
        self._read(store.parts["A"])
        self.cache = {}
        self.get("B")

    def _read(self, data):
        self.names.append(data)
        self.width = len(data)

    def get(self, k):
        if k not in self.cache:
            self.cache[k] = self.store.parts[k]
        return self.cache[k]

w = Store("main")
t = Sheets(w)
print(w.root, w.count, t.names, t.width, t.get("A"), t.cache)
try:
    Sheets(w, True)
except AttributeError as e:
    print(e)
print(hasattr(t, "cache"), hasattr(t, "other"))

def peek(o):
    try:
        return o.last
    except AttributeError as e:
        return str(e)

class Reg:
    all = []

    def show(self):
        return hasattr(self, "last"), getattr(self, "last", "none")

    def __init__(self, n):
        self.n = n
        Reg.all.append(self)
        print(peek(self), self.show())
        self.reset()
        self.last = n * 2
        print(peek(self), self.show())

    def reset(self):
        self.items = [self.n]
        self.count = 0

class Sub(Reg):
    def __init__(self, n):
        super().__init__(n)
        self.extra = self.total()
        self.more = 5

    def reset(self):
        super().reset()
        self.count = 7

    def total(self):
        try:
            return self.more
        except AttributeError as e:
            return repr(e)

s = Sub(3)
print(s.extra, s.count, s.items)
Reg(1)
print(len(Reg.all), Reg.all[0] is s)

class Num:
    def __init__(self, k):
        self.cb = lambda: self.v + k
        self.setup(k)
        self.v = k

    def setup(self, k):
        try:
            print(self.cb())
        except AttributeError as e:
            print(e)

print(Num(4).cb())

class C:
    def __init__(self, f):
        self.start(f)
        if f:
            self.late = 1
        self.end = 2

    def start(self, f):
        self.x = f

print(C(True).late, C(False).end)
try:
    print(C(False).late)
except AttributeError as e:
    print(e)

class A:
    def __init__(self, n):
        self.n = n
        self.setup()
        self.done = True

    def setup(self):
        self.x = self.n + 1

class B:
    def __init__(self):
        self.look()
        self.y = 1

    def look(self):
        print(self.y)

print(A(1).x, A(2).done)
try:
    B()
except AttributeError as e:
    print(e)

