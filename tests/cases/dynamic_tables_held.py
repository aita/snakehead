# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Dicts and sets whose types the inference finds, held by names of other types too: the very one."""
import json

sizes = {3004: (20, 90), 9: (30, 91)}
index = {}
for i, name in enumerate(["a", "b", "c"]):
    index[name] = i
seen = {1, 2, 3}
frozen = frozenset(["x", "y"])
nested = {"k": {1: 2}, "m": {}}


# (each beside something else, so that what comes out is an Any)
held_index = [index, 1]
held_sizes = [sizes, 1]
held_seen = [seen, 1]
held_frozen = [frozen, 1]
held_nested = [nested, 1]


raw = json.loads('{"kind": 9, "name": "b", "odd": 2.0, "none": null}')
print(sizes.get(raw["kind"]), sizes.get(raw["odd"]), sizes.get(raw["name"]), sizes.get(raw["none"]))
print(index.get(raw["name"]), index.get(raw["kind"]), raw["name"] in index, raw["kind"] in sizes)
print(sizes[raw["kind"]][0] + 1)
try:
    print(index[raw["none"]])
except KeyError as e:
    print("KeyError", e)

d = held_index[0]
d["z"] = 25
print(index, d is index, len(d), sorted(d), list(d.items()), d == index)
index["w"] = 7
print(d["w"], d.pop("a"), index)
for k, v in d.items():
    print(k, v + 1)
del d["b"]
print(index, "b" in d)
s = held_seen[0]
s.add(9)
print(sorted(seen), 9 in s, s is seen, len(s), s == seen)
seen.discard(1)
print(sorted(s), sorted(held_frozen[0]))
n = held_nested[0]
n["m"][5] = 6
n["k"][1] += 1
print(nested, n["m"] is nested["m"], n)
t = held_sizes[0]
print(t[9], t[9][1], max(t), t)
for pair in t.values():
    print(pair[0] + 1)
index.update({"q": 1})
d.setdefault("r", 2)
print(index, d.get("nope", 3))
index.clear()
print(d, bool(d))
