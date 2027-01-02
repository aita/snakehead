# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Slices of an object whose class is below list: read, stored and deleted, by the class's own methods and by the list's."""


class Stack(list):
    def top(self):
        return self[-1]


class Loud(list):
    def __getitem__(self, i):
        got = super().__getitem__(i)
        return ("part", got) if isinstance(i, slice) else got


class At:
    def __index__(self):
        return 1


s = Stack([1, 2, 3, 4, 5])
print(s[0:2], s[::2], s[-2:], s[::-1], s[9:], type(s[0:2]).__name__, s.top())
print(s[slice(1, 3)], s[At()], s[At():], s[True])
s[1:3] = [20, 30, 40]
print(s, len(s))
s[::2] = "abc"
print(s)
del s[1:3]
print(s, s.top())
del s[At()]
print(s)
for bad in (lambda: s["a"], lambda: s[1.5], lambda: s[9], lambda: s["a":]):
    try:
        print(bad())
    except (TypeError, IndexError) as e:
        print(type(e).__name__, e)
try:
    s[::2] = [1, 2, 3, 4, 5]
except ValueError as e:
    print(e)
w = Loud("xyz")
print(w[0], w[1:], w[:1][1])
