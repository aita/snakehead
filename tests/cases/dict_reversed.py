# SPDX-License-Identifier: MIT
"""reversed() of a dict: its keys from the last, live, as reversed(d.keys())."""

from collections import defaultdict

d = {"a": 1, "b": 2, "c": 3}
for k in reversed(d):
    print(k)
d.pop("b")
print(list(reversed(d)), [k + "!" for k in reversed(d)], next(reversed(d)))
e: dict[int, list[int]] = {}
print(list(reversed(e)))
for n in range(3):
    e[n] = [n]
it = reversed(e)
print(next(it))
try:
    for n in reversed(e):
        e[n + 10] = []
except RuntimeError as err:
    print(err)
print(dict(zip(reversed(d), [1, 2])))
c: defaultdict[str, int] = defaultdict(int)
c["x"] += 1
c["y"] += 1
print(list(reversed(c)))
