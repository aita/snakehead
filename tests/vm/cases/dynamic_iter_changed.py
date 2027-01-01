# snakehead: mode=python
"""A dict or a set changed while it is iterated, and iterators of them, as CPython has them."""

def f(d):
    try:
        for k in d:
            d.pop(k)
    except RuntimeError as e:
        print("pop", e)


def g(d):
    try:
        for k in d:
            del d[k]
    except RuntimeError as e:
        print("del", e)


def h(d):
    try:
        for k in d:
            d[k + "x"] = 1
    except RuntimeError as e:
        print("insert", e)


def i(d):
    try:
        for k, v in d.items():
            d[k + "y"] = 1
    except RuntimeError as e:
        print("items", e)


def s(x):
    try:
        for k in x:
            x.add(k + 100)
    except RuntimeError as e:
        print("add", e)
    try:
        for k in x:
            x.discard(k)
    except RuntimeError as e:
        print("discard", e)


f({"a": 1, "b": 2})
g({"a": 1, "b": 2})
h({"a": 1, "b": 2})
i({"a": 1, "b": 2})
s({1, 2, 3})


def swap(d):
    for k in d:
        print("at", k)
        if "a" in d:
            del d["a"]
            d["c"] = 1
    print(d)


def keys_changed(d):
    n = 0
    try:
        for k in d:
            d.pop(k)
            d[k] = n
            n += 1
    except RuntimeError as e:
        print(n, e)


def live(d):
    for k, v in d.items():
        d["z"] = 9
        print(k, v)
    for v in d.values():
        print(v)


def again(d):
    it = iter(d)
    print(next(it))
    d[5] = 5
    for _ in range(2):
        try:
            next(it)
        except RuntimeError as e:
            print(e)
    del d[5]
    try:
        print(next(it))
    except RuntimeError as e:
        print(e)
    print(list(enumerate(d)), list(zip(d, d.values())))


def ended(x):
    it = iter(x)
    print(list(it))
    x.add(77)
    print(list(it), next(it, "none"))
    for k in list(x):
        x.discard(k)
    print(x, len(x))


swap({"b": 0, "a": 1})
keys_changed({"a": 1, "b": 2})
keys_changed({1: 1, 2: 2})
live({"a": 1, "z": 2})
live({1: 1, "z": 2})
again({1: 1, 2: 2})
ended({3, 4})
print(sorted(k for k in {2: 1, 1: 2}), {k: v for k, v in {"q": 1}.items()}, [x for x in {1, 2.5, (1, 2)}])
