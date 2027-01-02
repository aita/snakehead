# snakehead: mode=python
"""ChainMap and OrderedDict without hints: their live views with the operators of a set, and what a mapping has."""
import collections
from collections import ChainMap, OrderedDict
c = ChainMap({'a': 1}, {'b': 2})
k = c.keys(); v = c.values(); i = c.items()
print(type(k).__name__, k == {'a', 'b'}, k & {'a'}, k | {'z'} == {'a','b','z'}, k - {'a'}, sorted(k), isinstance(k, dict))
c['q'] = 1
print(len(k), list(v), list(i), ('q', 1) in i, 5 in v, i)
print(isinstance(c, dict), type(c).__name__, c == {'a': 1, 'b': 2, 'q': 1}, c != {}, c.copy() is c)
print({'z': 1} | c, c | {'z': 1})
d = {}
d.update(c); print(d)
for a, b in c.items(): print(a, b)
try: c.popitem(1)
except TypeError as e: print("TypeError")
print(c.fromkeys("ab", 0), ChainMap.fromkeys("xy"))
try: print(k[0])
except TypeError as e: print(e)
print({**c})
print(c.new_child(z=1), c.parents)
print(c.pop('zz', None), c.setdefault('b', 7), c.setdefault('w'), c)
c.update(r=3); c.update([(1, 2)]); c.update({3: 4}, s=1); print(c)
try: c.popitem(); print(c); c.clear(); c.popitem()
except KeyError as e: print(e)
print(c)
from collections import defaultdict
ee = ChainMap(defaultdict(int), {'b': 2})
print(ee['b'], ee, "zz" in ee)
class Sub(ChainMap):
    def __missing__(self, key): return key * 2
s = Sub({'a': 1}); print(s['q'], s.new_child(), type(s.copy()).__name__, 'q' in s, s.get('q', 0))
print(k ^ {'a', 'b', 'zz'} == {'zz'} , sorted({'a', 'k'} - k), {'b'} <= k, k >= {'b'}, k.isdisjoint([1]), k == [1])
try: print(c['nope'])
except KeyError as x: print(repr(x))
try: c.pop('nope')
except KeyError as x: print(repr(x), x.__cause__, x.__suppress_context__)
try: del c['nope']
except KeyError as x: print(repr(x))


def ordered():
    od = OrderedDict([("a", 1), ("b", 2)])
    k, v, i = od.keys(), od.values(), od.items()
    print(k, v, i, len(k), len(v), 'a' in k, 2 in v, ('a', 1) in i, ('a', 2) in i)
    od['c'] = 3
    print(k, list(v), [x for x in i], sorted(i, reverse=True), dict(i), dict(od))
    print(k & {'a'}, k == {'a','b','c'}, {'a','b','c'} == k, k == {'a':1,'b':2,'c':3}.keys(), {'a':1,'b':2,'c':3}.keys() == k, k - {'a', 'b'}, {'a', 'z'} - k)
    print(list(reversed(k)), list(reversed(i)), list(reversed(od)), type(k).__name__)
    for a, b in od.items(): print(a, b)
    for n, (a, b) in enumerate(od.items()): print(n, a, b)
    print(max(od.values()), sum(od.values()), list(zip(od.keys(), od.values())), od == {'a':1,'b':2,'c':3})
    print([*k], {**od}, set(k) == {'a','b','c'}, tuple(v), ",".join(k), list(map(str, v)))
    a, b, c = od.items(); print(a, b, c)
    print(k <= {'a','b','c','d'}, k.isdisjoint({'q'}), k == ['a'], v == v, i == i)


ordered()
