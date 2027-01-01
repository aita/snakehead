# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A module variable read before the top binds it: NameError, not None.
import sys


def show(f):
    try:
        print(f())
    except NameError as z:
        print(type(z).__name__, z)


def early():
    return config["a"]


def bump():
    global count
    count += 1
    return count


def setit(v):
    global made
    made = v


def get():
    return made


show(early)
show(bump)
show(get)
config = {"a": 1, "b": [1, "x"]}
count = 0
count = 0.5
show(early)
show(bump)
setit("m")
show(get)
setit(3)
show(get)
if len(sys.argv) > 9:
    made = None
print(made)


try:
    total += 1
except NameError as e:
    print(e)
try:
    print([total for i in range(3)])
except NameError as e:
    print(e)
try:
    f = lambda: total
    f()
except NameError as e:
    print(e)
for k, total in [(1, 2), ("a", "b")]:
    print(k, total)
    total = total * 2
print(k, total, f())
while True:
    try:
        n = next(it)
    except NameError:
        it = iter([1, "a"])
        continue
    except StopIteration:
        break
    print(n)
print(n)
