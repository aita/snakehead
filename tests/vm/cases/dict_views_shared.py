"""Views of a dict in variables: each shows the dict as it is now, whatever the types of its keys."""


def show(d: dict[str, int]) -> None:
    ks = d.keys()
    vs = d.values()
    it = d.items()
    d["z"] = 26
    print(len(ks), len(vs), len(it))
    print(ks, vs, it)
    print("z" in ks, 26 in vs, ("z", 26) in it, ks == {"a", "z"}, ks & {"a"})
    print([k for k in ks], [v for v in vs], [p for p in it])
    print(list(ks), sorted(vs), max(vs), sum(vs), sorted(set(ks)))
    for k, v in it:
        print(k, v)
    print(list(reversed(ks)), bool(ks), next(iter(vs)))
    e = {"a": 1, "z": 26}
    print(e.keys() == ks, e.items() == it, list(zip(ks, vs)), list(enumerate(vs)))
    print(",".join(ks), *vs)


show({"a": 1})


def floats(d: dict[float, int]) -> None:
    ks = d.keys()
    it = d.items()
    d[2.5] = 1
    print(len(ks), ks, it, 2.5 in ks, (2.5, 1) in it, [v for _, v in it], list(reversed(ks)))


floats({1.0: 3})
