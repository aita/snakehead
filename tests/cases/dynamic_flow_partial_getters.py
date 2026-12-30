# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""functools.partial() and cmp_to_key(), operator.itemgetter() and attrgetter(): the functions they call keep their types (Flow, App)."""
from functools import partial, cmp_to_key
from operator import itemgetter, attrgetter
from collections import namedtuple
P = namedtuple("P", "x y")
def add3(a, b, c):
    return a + b + c
def by_len(a, b):
    return len(a) - len(b)
f = partial(add3, 1, c=3)
g = partial(f, 5)
print(f(2), g(), f(2, c=10))
words = ["ccc", "a", "bb"]
print(sorted(words, key=cmp_to_key(by_len)), max(words, key=cmp_to_key(by_len)))
rows = [("a", 2, 1.5), ("b", 1, 2.5)]
for name, n, w in sorted(rows, key=itemgetter(1, 2)):
    print(name, n + 1, w)
second = itemgetter(1)
print(second(rows[0]) + 1, itemgetter("k")({"k": 5}))
ps = [P(2, "b"), P(1, "a")]
ps.sort(key=attrgetter("x"))
print(ps[0].x + 1, attrgetter("x", "y")(ps[1]))
class Btn:
    def __init__(self, cb):
        self.cb = cb
    def click(self):
        return self.cb("!")
def hello(who, mark):
    return "hi " + who + mark
print(Btn(partial(hello, "bob")).click(), list(map(partial(add3, 1, 2), [3, 4])))
print(partial(add3, 1).args)
