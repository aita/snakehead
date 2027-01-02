# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A module variable read before it has a value is CPython's NameError, wherever it is read.
import sys


def early():
    return late


def later():
    return cfg


def bump():
    global count
    count += 1


def tried(f):
    try:
        return f()
    except NameError as e:
        return str(e)


print(tried(early))
late = 3
print(tried(early))
if len(sys.argv) > 9:
    cfg = {}
print(tried(later))
for item in []:
    pass
try:
    print(item)
except NameError as e:
    print(e)
try:
    text = unicode2
except NameError:
    unicode2 = str
print(unicode2(5))
try:
    w = int("x")
except ValueError:
    pass
try:
    print(w + 1)
except NameError as e:
    print(e)
print(tried(bump))
count = 1
bump()
print(count)
while True:
    n = 1
    break
print(n, [n for _ in range(2)], (lambda: n)())
try:
    print([zz for _ in range(1)])
except NameError as e:
    print(e)
zz = None
print(zz, tried(lambda: zz))


class A:
    def go(self): return tag
    def __str__(self): return "A" + tag
def t(f):
    try: return f()
    except NameError as e: return e
a = A()
print(t(a.go), t(a.__str__))
try: print(a)
except NameError as e: print(e)
try: print(sorted([3, 1], key=lambda x: x * sign))
except NameError as e: print(e)
tag = "!"; sign = -1
print(a, a.go(), sorted([3, 1], key=lambda x: x * sign))
