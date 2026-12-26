import across as api
xs, d, s, fs, t = [1, 2], {"a": 1}, {1}, frozenset([1]), (1, [2])
api.keep(xs); api.keep(d); api.keep(s); api.keep(fs); api.keep(t)
def kinds(x):
    r = [isinstance(x, list), isinstance(x, dict), isinstance(x, set), isinstance(x, frozenset), isinstance(x, tuple), isinstance(x, (int, list)), isinstance(x, (str, dict)), isinstance(x, (int, set, frozenset)), isinstance(x, int), isinstance(x, object)]
    match x:
        case [a, b]:
            r.append(("two", a, b))
        case {"a": v}:
            r.append(("map", v))
        case _:
            r.append("other")
    match x:
        case list():
            r.append("list()")
        case dict():
            r.append("dict()")
        case set():
            r.append("set()")
        case tuple():
            r.append("tuple()")
        case frozenset():
            r.append("fs()")
    r.append(type(x) is list)
    r.append(type(x) == dict)
    r.append(type(x).__name__)
    return r
for x in [xs, d, s, fs, t, api.KEPT[0], api.KEPT[-1]]:
    print(kinds(x))
def only(x):
    if isinstance(x, list):
        x.append(9)
        return len(x), x[0], x[-1], x[0:2]
    if isinstance(x, dict):
        x["k"] = 2
        return len(x), x.get("a"), list(x)
    if isinstance(x, set):
        x.add(5)
        return len(x), 5 in x
    return None
print(only(xs), only(d), only(s), xs, d, s)
if not isinstance(xs, list):
    print("bad")
def hint(x: list) -> int:
    return len(x)
print(hint(xs))
def hint2(x: "list | None") -> int:
    return 0 if x is None else len(x)
print(hint2(xs))
big, none, empty, fl = 10**30, (), b"", 0.5
for x in (big, none, empty, fl, "a", "", True):
    print(api.ret(x) is x, [api.ret(x)][0] is not x)
