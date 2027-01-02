# snakehead: mode=python
def gen():
    yield 1


def f(name, v):
    r = []
    for a in ("__iter__", "__next__", "__len__", "__getitem__", "send", "throw", "close", "append", "keys", "no_such", "__class__", "__name__"):
        try:
            if hasattr(v, a):
                r.append(a)
        except Exception as e:
            r.append(f"{a}: {type(e).__name__} {e}")
    print(name, r)


f("gen", gen())
f("iter", iter([1]))
f("map", map(str, [1]))
f("zip", zip([1], [2]))
f("enumerate", enumerate([1]))
f("genexp", (x for x in [1]))
f("reversed", reversed([1]))
f("range", range(3))
f("list", [1])
f("dict", {1: 2})
f("set", {1})
f("str", "a")
f("int", 1)
f("keys", {1: 2}.keys())
f("tuple", (1,))
