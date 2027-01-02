# snakehead: mode=python
"""A set of strs in dynamic code: their hashes are CPython's under the same seed, which the tests set."""

print({"a" + "b", "c", 3}, {3, "c", "ab"})
xs = ["x", "yy", "", "zé", 4, "a longer one", ("t", 1)]
print(set(xs), hash("c"), hash(("a", "")))
d = {"b": 1, "a": 2}
print(d, d["a"], "b" in d)
