# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
import json
import re
import os
import sys
data = json.loads('{"a": 1, "b": 2.5, "c": "s", "d": [1, "x", null, true], "e": {"f": null}, "g": 12345678901234567890}')
def total(d):
    t = 0
    for k in ["a", "b", "g"]:
        t = t + d[k]
    return t
class Rec:
    def __init__(self, v):
        self.v = v
recs = [Rec(v) for v in data.values()]
print(total(data), [type(r.v).__name__ for r in recs], data["d"][0] + 1, data["d"][1] * 2, data["e"]["f"] is None, json.dumps(data, sort_keys=True))
parts = "a,1,2.5".split(",")
vals = [parts[0], int(parts[1]), float(parts[2])]
print(vals, [v * 2 for v in vals], os.environ.get("NO_SUCH_VAR"), len(sys.argv) > 0, type(sys.maxsize).__name__)
r = Rec(os.environ.get("NO_SUCH_VAR_2"))
r2 = Rec(os.environ.get("PATH"))
print(r.v is None, type(r2.v).__name__, divmod(7, 2), "x".join(map(str, [1, None, 2.5])), "%s %d %.1f %r" % (None, True, 2, "s"), "{} {!r} {:>4}".format(1, "a", 2.5), f"{1.0:g} {2 ** 70:,} {True!s}")
