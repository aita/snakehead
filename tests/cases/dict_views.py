# d.keys(), d.values() and d.items() as values are live views, as CPython's:
# len, iteration, `in`, repr, equality (keys and items views as sets, values views
# by identity), set operators, and the change of the dict seen through a view made before.
def main() -> None:
    d: dict[str, int] = {"a": 1, "b": 2}
    ks = d.keys()
    vs = d.values()
    its = d.items()
    print(ks, vs, its)
    print(len(ks), len(vs), len(its), "a" in ks, "z" in ks, 2 in vs, 5 in vs, ("a", 1) in its, ("a", 2) in its)
    d["c"] = 3
    del d["a"]
    print(ks, vs, its, len(ks))
    print(repr(ks), str(vs), f"{its}")
    for k in ks:
        print("key", k)
    for v in vs:
        print("value", v)
    for k, v in its:
        print("item", k, v)
    print(list(ks), sorted(vs), list(its), tuple(ks), sum(vs), max(vs), min(ks))
    print([k + "!" for k in ks], {v * 2 for v in vs} == {4, 6}, ", ".join(ks), any(v > 2 for v in vs))
    print(sorted(set(ks)), sorted(ks & {"b", "x"}), sorted(ks | {"x"}), sorted(ks - {"b"}), sorted(ks ^ {"b", "y"}))
    e: dict[str, int] = {"c": 30, "b": 20}
    print(ks == e.keys(), ks == {"b", "c"}, {"b", "c"} == ks, ks != {"b"}, its == e.items())
    print(vs == vs, d.values() == d.values(), vs != d.values())
    print(sorted(d.keys() & e.keys()), sorted(d.items() - {("b", 2)}))
    if ks:
        print("not empty")
    empty: dict[str, int] = {}
    print(empty.keys(), empty.values(), empty.items(), bool(empty.keys()), not empty.values())
    for i, k in enumerate(ks):
        print(i, k)
    for k, v in zip(ks, vs):
        print(k, v)
    print(list(reversed(ks)), list(map(len, ks)))
    nums: dict[int, float] = {1: 0.5, 2: 1.5}
    print(nums.keys(), nums.values(), nums.items(), 1 in nums.keys())
    it = iter(vs)
    print(next(it), list(it), list(enumerate(its)), list(filter(lambda k: k > "b", ks)))
    try:
        for k in ks:
            d["new" + k] = 0
    except RuntimeError as err:
        print("RuntimeError:", err)
    try:
        for k, v in zip(ks, vs):
            del d[k]
    except RuntimeError as err:
        print("RuntimeError:", err, len(d))
    try:
        for k in reversed(d.keys()):
            d.pop(k)
    except RuntimeError as err:
        print("RuntimeError:", err, len(d))


main()
