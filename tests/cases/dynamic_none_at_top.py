# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Names of a module's top that are None or a number, a str by turns: loops over them, and functions that read and set them."""
import sys
x = 5 if len(sys.argv) > 1 else None
y = None if len(sys.argv) > 1 else 5
print(x, y)
def f(): return x, y
print(f())
z = [1, None, 2.5]
for q in z:
    print(q)
for a, b in ((1, None), (None, "b")):
    print(a, b)
def g():
    global x
    x = None
g()
print(x is None, x)


class Counts:
    size = len
    magnitude = abs

    def both(self):
        return self.size([1, 2]), self.magnitude(-3)


print(Counts().both(), Counts.size("abc"))


async def never_awaited(n=None):
    return n


async def numbers():
    yield 1
