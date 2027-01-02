# snakehead: mode=python
# d[k] and d[k] = x of dicts whose keys have no known type: strs and ints are found at once, all others by
# their __hash__ and __eq__, and both kinds meet in one table.


class Key:
    calls = 0

    def __init__(self, of):
        self.of = of

    def __hash__(self):
        return hash(self.of)

    def __eq__(self, other):
        Key.calls += 1
        if isinstance(other, Key):
            return self.of == other.of
        return self.of == other


class Bad:
    def __hash__(self):
        return hash("bad")

    def __eq__(self, other):
        raise ValueError("no ==")


def lookup(d, k):
    try:
        return d[k]
    except KeyError as e:
        return "KeyError " + str(e)
    except (TypeError, ValueError) as e:
        return type(e).__name__ + " " + str(e)


def numbers():
    d = {}
    ints = [0, 1, -1, -2, 7, 8, 2**47 - 1, -(2**47), 2**47, 2**60 - 1, 2**60, -(2**60), 2**61 - 1, 2**61 - 2, 2**62, 2**63, -(2**61) + 1, 2**100]
    for i in ints:
        d[i] = "i" + str(i)
    print(len(d), [lookup(d, i) == "i" + str(i) for i in ints])
    d[True] = "true"
    d[0.0] = "zero"
    d[-2.0] = "-two"
    d[float(2**60)] = "2**60"
    print(len(d), d[1], d[0], d[False], d[-2], d[2**60], lookup(d, 1.5), lookup(d, 9), lookup(d, "1"), lookup(d, None))
    print(list(d)[:5])


def objects():
    d = {"a": 1, 5: 2}
    d[Key("a")] = 10
    d[Key(5)] = 20
    d[Key("own")] = 30
    print(len(d), d["a"], d[5], d["own"], d[Key("a")], d[Key("own")], Key.calls)
    d["own"] = 31
    d[None] = "none"
    d[("a", 1)] = "pair"
    print(len(d), d["own"], d[None], d["a", 1], Key.calls)
    d[Bad()] = 0
    print(lookup(d, "bad"), lookup(d, [1]), lookup(d, "good"))
    try:
        d["bad"] = 1
    except ValueError as e:
        print("store:", e, len(d))


def mixed(n):
    d, seed, seen = {}, 12345, 0
    for i in range(n):
        seed = (seed * 1103515245 + 12345) % 2147483648
        r = seed >> 8
        k = r % 97
        kind = r // 97 % 7
        if kind < 3:
            k = "k" + str(k)
        elif kind == 3:
            k = k + 0.0
        elif kind == 4:
            k = (k, "t")
        what = r // 700 % 5
        if what < 3:
            d[k] = i
        elif what == 3:
            seen += k in d
        elif k in d:
            seen += d[k]
            del d[k]
    print(len(d), seen, sum(d.values()), list(d.items())[:6])
    out = []
    try:
        for k in d:
            out.append(k)
            if len(out) == 3:
                d["new"] = 1
    except RuntimeError as e:
        print(e, len(out))


def grown():
    d = {}
    for i in range(240):
        d["w" + str(i)] = [i]
        if i % 3 == 0:
            d[i] = d["w" + str(i // 2)]
    total = 0
    for i in range(0, 240, 3):
        d[i].append(1)
        total += len(d["w" + str(i // 2)])
    print(len(d), total)
    e = d.copy()
    d.clear()
    print(lookup(d, "w1"), len(e), e["w1"])
    d["w1"] = 1
    print(d)


numbers()
objects()
mixed(20000)
grown()
