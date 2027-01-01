# SPDX-License-Identifier: MIT
# snakehead: mode=python
# x op= v, x[i] and x.m() of an x that may be None: what is evaluated, in which order, and what is stored.
class B:
    def __init__(self): self.xs = None
    def fill(self): self.xs = [1, 2]
    def swap(self): self.xs = [9]; return [3]
b = B(); b.fill()
b.xs += b.swap()
print(b.xs)
class B2:
    def __init__(self): self.xs = None
    def fill(self): self.xs = 1
    def swap(self): self.xs = 9; return 3
b2 = B2(); b2.fill()
b2.xs += b2.swap()
print(b2.xs)
class B3:
    def __init__(self): self.xs = None
    def fill(self): self.xs = [1, 2]
    def swap(self): self.xs = [9]; return [3]
    def go(self): self.xs += self.swap(); return self.xs
b = B3(); b.fill()
print(b.go())
c = B3()
try: c.xs += c.swap()
except TypeError as e: print(e, c.xs)
