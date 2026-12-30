# SPDX-License-Identifier: MIT
"""Attributes that a method other than __init__ gives a value first: declared by that assignment, and CPython's AttributeError
where they are read before it."""


class File:
    def __init__(self, a):
        self.a = a

    def open(self, name):
        self.name = name
        self.items = []
        self.last = None

    def add(self, x):
        self.items.append(x)
        self.last = x


class Below(File):
    def go(self):
        self.z = self.a + 1
        return self.z


class Unset:
    def set(self, v):
        self.v = v

    def show(self):
        try:
            print(self.v)
        except AttributeError as e:
            print(e)


class Token:
    def next(self, n):
        if n == 0:
            self.text = None
        else:
            self.text = "x" * n
        return self.text


class Counted(Token):
    def __init__(self):
        self.other = 1


f = File(1)
f.open("n")
f.add(3)
print(f.name, f.items, f.last)
print(Below(4).go())
u = Unset()
u.show()
u.set("s")
u.show()
print(u.v)
t = Token()
print(t.next(0), t.next(2), t.text)
c = Counted()
c.next(1)
print(c.text, c.other)


class Prepared:
    def __init__(self):
        self.setup()

    def setup(self):
        self.n = 1
        self.names = ["a"]

    def show(self):
        return self.n, self.names


print(Prepared().show())


class Switch:
    def __enter__(self):
        self.on = True
        return self

    def __exit__(self, *a):
        self.on = False


with Switch() as s:
    print(s.on)
print(s.on)
