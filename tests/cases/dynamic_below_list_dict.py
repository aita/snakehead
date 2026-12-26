# snakehead: dynamic
# Classes below list and dict: their own methods, overridden ones, and what takes a list or a dict.
class Stack0(list):
    def push(self, x): self.append(x)
    def top(self): return self[-1]
    @property
    def empty(self): return len(self) == 0
s = Stack0()
s.push(1); s.push(2); s.append(3)
print(s, s.top(), s.pop(), len(s), s.empty, s[0:1], type(s[0:1]).__name__, isinstance(s, list), [x for x in s])
print(s == [1, 2], [1, 2] == s, s + [5], [0] + s, s * 2, 2 in s, sorted(s, reverse=True), bool(Stack0()), list(s), *s)
s += [7]; s[0] = 9; del s[1]; print(s, type(s).__name__, s.index(7), max(s), sum(s), ",".join(map(str, s)))
t = Stack0([3, 1, 2]); t.sort(); print(t, t.count(1), repr(t), f"{t}", str(t)); a, b, c = t; print(a, b, c)
for i, x in enumerate(t): print(i, x, end=" ")
print(list(zip(t, "abc")), tuple(t), set(t) == {1, 2, 3}, t[::-1])


class Config1(dict):
    def __getattr__(self, name):
        try: return self[name]
        except KeyError: raise AttributeError(name) from None
c = Config1(a=1, b={"x": 2})
print(c.a, c["b"], c, len(c), "a" in c, isinstance(c, dict), c.get("z", 5), dict(c), {**c}, list(c), c == {"a": 1, "b": {"x": 2}})
c["n"] = 3; c.update(m=4); print(c.n, sorted(c.items(), key=str), c.pop("n"), c.keys(), type(c.copy()).__name__)
try: c.nope
except AttributeError as e: print("no", e)


class Low2(dict):
    def __setitem__(self, k, v): super().__setitem__(k.lower(), v)
    def __getitem__(self, k): return super().__getitem__(k.lower())
    def __missing__(self, k): return "missing " + k
d = Low2(); d["AbC"] = 1; print(d, d["ABC"], d["Zed"], len(d))
class Cnt2(dict):
    def __init__(self, xs=()):
        for x in xs: self[x] = self.get(x, 0) + 1
    def most(self): return max(self, key=self.get)
k = Cnt2("banana"); print(k, k.most(), sum(k.values()))
class LRU2(dict):
    def __init__(self, n, *a, **k): super().__init__(*a, **k); self.n = n
    def __setitem__(self, k, v):
        dict.__setitem__(self, k, v)
        while len(self) > self.n: del self[next(iter(self))]
l = LRU2(2, x=1); l["y"] = 2; l["z"] = 3; print(l, l.n)


import json
class D3(dict): pass
class L3(list): pass
print(json.dumps(D3(a=L3([1, 2])), sort_keys=True), json.dumps([L3("ab")]))
def show(**k): return sorted(k)
def star(*a): return a
print(show(**D3(q=1)), star(*L3([1, 2])), "%(a)s" % D3(a=1), D3(a=1) | {"b": 2}, {"b": 2} | D3(a=1), D3.fromkeys("ab", 0))
try: {D3(): 1}
except TypeError as e: print(e)
try: L3()[0]
except IndexError as e: print(e)
try: D3()["k"]
except KeyError as e: print(repr(e))
x = L3([1]); y = x; y.append(2); print(x is y, x, L3([1]) < L3([2]), L3([1]) != [1])


class Matrix4(list):
    def __init__(self, rows): super().__init__(list(r) for r in rows); self.shape = (len(self), len(self[0]))
    def __getitem__(self, key):
        if isinstance(key, tuple): return list.__getitem__(self, key[0])[key[1]]
        return list.__getitem__(self, key)
    def __mul__(self, o): return Matrix4([[sum(a * b for a, b in zip(r, c)) for c in zip(*o)] for r in self])
m = Matrix4([[1, 2], [3, 4]]); print(m[0, 1], m[1], m * m, m.shape, (m * m).shape)


import copy, pprint
class D5(dict[str, int]): kind = "d"
class E5(D5):
    def __init__(self, *a):
        self.log = []
        super().__init__(*a)
    def __setitem__(self, k, v): self.log.append(k); super().__setitem__(k, v)
ed = E5({"a": 1}); ed["b"] = 2; ed.setdefault("c", 3); print(ed, ed.log, ed.kind, vars(ed))
x = copy.deepcopy(D5(ed)); x["q"] = 9; print(ed, x, type(x).__name__)
match ed:
    case {"a": n}: print("a is", n)
print({**ed, "z": 1}, dict(ed, y=2), [*ed], ed.items() == {"a": 1, "b": 2, "c": 3}.items(), str(ed), "%s" % ed, f"{ed!r:>40}")
pprint.pprint(ed)
for k, v in ed.items(): print(k, v, end=";")
print(); del ed["a"]; print(ed, bool(E5()), ed != {}, "b" in ed.keys(), len(ed))


import heapq, bisect
class L6(list): pass
l = L6([5, 3, 8]); heapq.heapify(l); print(l[0]); heapq.heappush(l, 1); print(heapq.heappop(l), sorted(l))
l.sort(); bisect.insort(l, 4); print(l)
match L6([1, 2]):
    case [a, b]: print("two", a, b)
a = [0]; a.extend(l); a += L6([1]); a[0:1] = L6([9, 9]); print(len(a), a[:2], [L6([1])] == [[1]], L6([1]) in [[1]])
print("x" if isinstance(l, (list, tuple)) else "y", type(l) is list, issubclass(L6, list), type(l) == L6)
def total(xs):
    if isinstance(xs, list): return sum(total(x) for x in xs)
    return xs
print(total(L6([1, [2, L6([3])], 4])), total([1, [2]]))
n = L6([[1], [2]]); n[0].append(5); print(n, L6(range(3)), L6("ab") + L6("c"), len(L6([1]) * 3), any(L6([0, 1])), min(L6([4, 2])))


class Node7(list):
    def __init__(self, tag, *kids):
        super().__init__(kids); self.tag = tag
    def __repr__(self): return f"<{self.tag}{''.join(' ' + repr(k) for k in self)}>"
    def __eq__(self, o): return isinstance(o, Node7) and self.tag == o.tag and list.__eq__(self, o)
n = Node7("a", Node7("b"), Node7("c", 1)); print(n, n == Node7("a", Node7("b"), Node7("c", 1)), n == Node7("a"), len(n), n[1][0])
n.insert(0, "s"); print(n, n.pop(0), [k.tag for k in n]); n.reverse(); print(n)


class Inv8(dict):
    def __init__(self, **k): super().__init__(k); self["n"] = len(self)
    def total(self): return sum(v for v in self.values())
    def __iadd__(self, o): self[o] = 1; return self
    def __contains__(self, k): return k == "magic" or super().__contains__(k)
i = Inv8(a=2, b=3); i += "q"; print(i, i.total(), "magic" in i, "q" in i, "w" in i, i.get("magic"))
