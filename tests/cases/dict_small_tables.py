# Dicts around the sizes at which their tables change (5, 10 and 15 entries), against a list of pairs that does the same.
class Model:
    def __init__(self) -> None:
        self.keys: list[str] = []
        self.values: list[int] = []

    def set(self, k: str, v: int) -> None:
        if k in self.keys:
            self.values[self.keys.index(k)] = v
        else:
            self.keys.append(k)
            self.values.append(v)

    def drop(self, k: str) -> None:
        i = self.keys.index(k)
        del self.keys[i]
        del self.values[i]


def check(d: dict[str, int], m: Model) -> None:
    assert list(d) == m.keys and list(d.values()) == m.values and len(d) == len(m.keys)
    for i, k in enumerate(m.keys):
        assert d[k] == m.values[i] and k in d


def random_ops(seed: int, names: int, steps: int) -> int:
    d: dict[str, int] = {}
    m = Model()
    x = seed
    total = 0
    for step in range(steps):
        x = (x * 1103515245 + 12345) & 0x7FFFFFFF
        k = "key" + str((x >> 8) % names)
        what = (x >> 20) % 10
        if what < 4:
            d[k] = step
            m.set(k, step)
        elif what < 7:
            assert (k in d) == (k in m.keys)
            if k in d:
                v = d.pop(k)
                m.drop(k)
                total += v
                if what == 6:
                    d[k] = v
                    m.set(k, v)
        elif what == 7 and len(d) > 0:
            k, v = d.popitem()
            assert k == m.keys[-1] and v == m.values[-1]
            m.drop(k)
        elif what == 8:
            if d.setdefault(k, step) == step:
                m.set(k, step)
        elif step % 97 == 0:
            d.clear()
            m = Model()
        elif step % 7 == 0:
            d = d.copy()
        else:
            d[k] = d.get(k, 0) + 1
            m.set(k, d[k])
        check(d, m)
    return total


def literals(i: int, s: str) -> None:
    print({i: 1}, {i: 1, 2: 2}, {"a": i, "b": 2}, {s: 1, "a": 2, s + "": 3})
    print({"a": 1, "b": 2, "c": 3, "d": 4, s: 5})
    print({"a": 1, "b": 2, "c": 3, "d": 4, "e": 5, s: i})
    print({1: 1, 2: 2, 3: 3, 4: 4, 5: 5, i: 6, 7: 7, 8: 8, 9: 9, 10: 10, 11: 11})
    d = {"a": 1, "b": 2, "c": 3, "d": 4, "e": 5, "f": 6, "g": 7, "h": 8, "i": 9, "j": 10, "k": 11, "l": 12, "m": 13, "n": 14, s: 15}
    print(d, len(d), d[s])
    small = {"a": 1.5, s: 2.5}
    for k in range(20):
        small[str(k)] = k / 2
        assert small[s] == 2.5 and len(small) == k + (2 if s == "a" else 3)
    print(small)
    pairs = {(i, 1): "x", (i, 2): "y", (3, 1): "z"}
    print(pairs, pairs[(i, 2)], pairs.get((i, 3), "none"))
    floats = {0.0: 1, -0.0: 2, 1.0: 3, float(i): 4}
    print(floats)
    several = [{"n": j, s: j * j} for j in range(4)]
    several[1]["n"] = 7
    several[2]["new"] = 8
    print(several)


def while_iterating() -> None:
    # a change that keeps the size is seen by the iteration only where the entries move, as in CPython
    for start in (3, 4, 5, 6, 10, 11):
        for changes in range(1, 9):
            d = {j: j for j in range(start)}
            seen: list[int] = []
            try:
                for k in d:
                    seen.append(k)
                    if len(seen) <= changes:
                        del d[k]
                        d[k + 100] = k
            except RuntimeError as e:
                seen.append(-1)
                print(start, changes, seen, e)
            else:
                print(start, changes, seen)


def same_key_again() -> int:
    d = {j: j for j in range(3000)}
    for j in range(200000):
        d[7] = d.pop(7) + 1
    for j in range(200000):
        d[-1] = j
        d.popitem()
    return d[7] + len(d)


n = 0
for seed in range(12):
    n += random_ops(seed, 3 + seed * 2, 400)
print(n)
literals(6, "a")
literals(2, "zz")
while_iterating()
print(same_key_again())
