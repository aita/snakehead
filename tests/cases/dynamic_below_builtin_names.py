# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""list's and dict's own methods of an object of a class below: dict.get(d, k), !=, dict(...) and |= call no method of the class's own."""
from collections import Counter, OrderedDict, defaultdict


class D(dict):
    def get(self, k, d=None): return "own"
    def __repr__(self): return "D!"
    def __eq__(self, o): return False
    def __contains__(self, k): return True
    def setdefault(self, k, d=None): return "sd"
    def pop(self, k, *d): return "p"
    def items(self): return "items"
    def __setitem__(self, k, v): print("set", k)
    def __missing__(self, k): return "miss " + k
    def __len__(self): return 99
class L(list):
    def append(self, x): print("own"); list.append(self, x)
    def pop(self, i=-1): return "own pop"
    def sort(self, *, key=None, reverse=False): print("own sort")
    def __getitem__(self, i): return "it"
    def __eq__(self, o): return False
    def index(self, v, *w): return -7
    def __len__(self): return 77


def by_name():
    d = D(a=1); l = L([3, 1, 2])
    dict.__setitem__(d, "b", 2)
    print(dict.get(d, "b"), dict.__repr__(d), dict.__contains__(d, "z"), dict.setdefault(d, "c", 3), dict.items(d), dict.__eq__(d, {"a": 1, "b": 2, "c": 3}))
    print(dict.pop(d, "c"), dict.pop(d, "c", 9), dict.__getitem__(d, "a"), dict.__getitem__(d, "zz"), list(dict.__iter__(d)), dict.copy(d), dict.values(d))
    dict.update(d, {"q": 1}, r=2); print(dict.keys(d), dict.__len__(d), len(d), d.get("a"))
    dict.__delitem__(d, "q"); dict.clear(d); print(dict.__len__(d))
    list.sort(l, reverse=True)
    print(l, list.__getitem__(l, 0), list.index(l, 1), list.__eq__(l, [3, 2, 1]), list.__contains__(l, 2), list.copy(l), list.pop(l), l.pop(), list.__len__(l), len(l))
    list.sort(l, key=lambda x: -x); list.insert(l, 0, 9); list.extend(l, [7]); list.remove(l, 3); list.reverse(l); list.append(l, 5); l.append(6)
    print(l, list.count(l, 7), list.__repr__(l))
    g = dict.get; print(g(d, "x", 5), [h(l) for h in (list.__len__, list.pop)], list(map(dict.__len__, [d, {1: 2}])))
by_name()

# a function given to the class later: list.append is not L's
class M(list): pass
def doubled(self, x): list.append(self, x * 2)
M.append = doubled
m = M(); m.append(4); print(m)

c = Counter("aab"); dict.update(c, {"a": 10}); print(c, dict.get(c, "a"), dict.__len__(c))
o = OrderedDict(a=1); print(dict.get(o, "a"), dict.__len__(o))
dd = defaultdict(list); print(dict.get(dd, "a"), dict.__getitem__(dd, "a"), dd, dict.setdefault(dd, "b", 1))
print(list.append([1], 2), dict.get({"a": 1}, "a"), list.__len__([1, 2]))
try: print(dict.get([1], 1))
except TypeError as e: print(e)

# != is list's and dict's own
class E(list):
    def __eq__(self, o): return True
class E2(E):
    def __ne__(self, o): print("own"); return True
class F(dict):
    def __eq__(self, o): return True
print(E([1]) == [2], E([1]) != [2], E([1]) != [1], E([1]) != E([1]), E2([1]) != [1], F(a=1) == {}, F(a=1) != {}, F(a=1) != {"a": 1}, E([1]) != 5, [2] != E([1]), {} != F())

# a list or a dict given to itself
class P(list): pass
class Q(dict): pass
a = P([1, 2]); a += a; a.extend(a); print(a, len(a))
b = P([1]); b.extend(P([2])); b += (3, 4); b.extend({5: 6}); b += "xy"; print(b)
b[0] = b; print(len(b), b[0] is b); b.append(b); print(len(b)); b = P(b); print(len(b))
a = P([1, 2]); a *= 2; print(a, a + a, [0] + a, a + [0])
x = [1]; x += P([2]); x.extend(P([3])); print(x)
d = Q(a=1); d.update(d); d |= d; print(d); d |= [("b", 2)]; d |= Q(c=3); print(d)

# dict(...) and |= call no update() of the class's, nor update() a __setitem__
class U(dict):
    def update(self, *a, **k): print("override"); super().update(*a, **k)
    def __setitem__(self, k, v): print("set", k); super().__setitem__(k, v)
u = U(a=1); print(u); u |= {"b": 2}; print(u); u.update(c=3); print(u, u | {"z": 1}); u["d"] = 4; u.setdefault("e", 5); print(u, U(self=1))

# fromkeys() of dict itself, and of the class
class K(dict):
    @staticmethod
    def plain(xs): return dict.fromkeys(xs)
    def make(self): return dict.fromkeys(["a"], 1), type(dict.fromkeys(["a"])) is dict
    @classmethod
    def of(cls): return cls.fromkeys(["z"], 0)
print(type(K.plain("ab")).__name__, K.plain("ab"), type(K.plain("ab")) is dict, K().make(), type(K.of()).__name__, type(K.fromkeys("q")).__name__, K.fromkeys("q"))

for f in (lambda: K(None), lambda: K().update(None), lambda: K(5), lambda: K([1]), lambda: K().update(3), lambda: K({}, {}), lambda: K().update({}, {}), lambda: P(None), lambda: P(5), lambda: P().extend(None)):
    try: print("ok", f())
    except (TypeError, ValueError) as e: print(type(e).__name__, e)
try: d |= None
except TypeError as e: print(e)
