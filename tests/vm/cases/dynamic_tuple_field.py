# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A tuple in a field that is read through a name of any type: one object, however often it is read.


class Box:
    def __init__(self, n):
        self.count = n
        self.pair = (n, n + 1)


def same(a, b):
    return a is b


def look(box):
    kept = box.pair
    print(kept is box.pair, same(kept, box.pair), same(box.pair, box.pair), id(kept) == id(box.pair))


box = Box(3)
look(box)
things = [box, None, "text"]
for t in things:
    if t is not None and t != "text":
        look(t)
try:
    print(box.missing)
except AttributeError as e:
    print(e)
