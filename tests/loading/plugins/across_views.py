import across as api
d = {"a": 1, "b": "x", 3: [1]}
ks, vs, its = d.keys(), d.values(), d.items()
i1, i2 = iter(d), iter(its)
print(next(i1), next(i2))
api.keep(d)
print(list(ks), list(vs), list(its), len(ks), len(vs), len(its))
print(next(i1), next(i2), list(reversed(ks)), list(reversed(its)), list(reversed(d)))
print("a" in ks, 1 in vs, ("a", 1) in its, ks, vs, its)
print(ks & {"a"}, ks | {"z"} == {"a", "b", 3, "z"}, ks - {"a", 3}, ks == {"a", "b", 3}, sorted(map(str, vs)))
print([k for k in ks], [v for v in vs], [k for k, v in its], tuple(ks), set(ks) == {"a", "b", 3})
d["n"] = 5
print(len(ks), list(ks), max(map(str, ks)), sum(1 for _ in vs))
a, *b = ks
print(a, b, list(vs))
print(d.keys().isdisjoint(["q"]), ks.isdisjoint({"a"}))
def kwf(**k):
    v = k.items()
    api.keep(k)
    return list(v), len(v)
print(kwf(a=1, b=2))
print(dict(zip(ks, vs)), enumerate(ks).__next__(), list(zip(ks, vs))[0])
