# SPDX-License-Identifier: MIT
import itm
import ui

print(ui.show(3))
r = itm.R(2)
for d in r.rows():
    print(d["k"], d)
for d in r:
    print(d)
for p in r.pairs():
    print(p[1])
for m in r.maybe():
    print(m is None)
print([len(x) for x in r.lists()])
