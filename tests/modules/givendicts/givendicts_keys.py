# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A dict that typed code took as a dict[str, Any] takes no key but a str from then on (docs/differences.md)."""

import givendicts_typed as t

d = {"a": 1}
t.same(d)
for change in (
    lambda: d.__setitem__(1, 2),
    lambda: d.setdefault(1, 2),
    lambda: d.update({1: 2}),
):
    try:
        change()
        print("changed")
    except TypeError as e:
        print(e)
try:
    d[1] = 2
except TypeError as e:
    print(e)
print("a" in d, 7 in d, d.get(7), len(d))

bad = {"a": 1, 2: 3}
for give in (lambda: t.fill(bad, "x"), lambda: t.pair((bad, 1)), lambda: t.Box(bad), lambda: t.maybe(bad)):
    try:
        give()
        print("taken")
    except TypeError:
        print("refused")
print(bad)
