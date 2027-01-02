# snakehead: mode=python
"""Pattern.groupindex is a read-only mapping (CPython's mappingproxy)."""
import re
p = re.compile(r'(?P<a>x)(?P<b>y)(z)')
g = p.groupindex
print(g, repr(g), dict(g), g['a'], len(g), list(g), 'a' in g, 'q' in g, type(g).__name__)
def attempt(f):
    try:
        return f()
    except Exception as e:
        return type(e).__name__, str(e)
def store(): g['other'] = 0
def drop(): del g['a']
print(attempt(store), attempt(drop), attempt(lambda: g['q']), attempt(lambda: g.pop('a')), attempt(lambda: g.clear()), attempt(lambda: hash(g)))
print(g.get('other'), g.get('b'), list(g.keys()), list(g.values()), list(g.items()), g == {'a': 1, 'b': 2}, g == p.groupindex, g != {}, bool(g), bool(re.compile('x').groupindex))
print(g | {'c': 9}, {'c': 9} | g, {**g, 'z': 1}, isinstance(g, dict), g.copy(), list(reversed(g)))
def f(**k): return k
print(f(**g))
c = g.copy(); c['new'] = 1
print(g, c, sorted(g), [k for k in g], max(g.values()))
print({'a': 1, 'b': 2} == g)
for m in re.finditer(r'(?P<k>\w)=(?P<v>\w)', 'a=1 b=2'):
    print({n: m.group(i) for n, i in m.re.groupindex.items()})
