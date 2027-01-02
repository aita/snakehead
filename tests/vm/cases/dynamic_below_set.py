# snakehead: mode=python
class S(set): pass
class F(frozenset): pass
s=S([1,2]); f=F([1,2])
ops = dict(or_=lambda s:s|{3}, ror=lambda s:{3}|s, and_=lambda s:s&{1}, sub=lambda s:s-{1}, xor=lambda s:s^{1}, copy=lambda s:s.copy(), union=lambda s:s.union([1]), inter=lambda s:s.intersection([1]), diff=lambda s:s.difference([1]), sym=lambda s:s.symmetric_difference([1]), rsub=lambda s:{5}-s, rand=lambda s:{1}&s, rfs=lambda s:frozenset([1])|s)
for n in ops: print(n, type(ops[n](s)).__name__, type(ops[n](f)).__name__, ops[n](s) == ops[n](f))
print(repr(s),repr(f),repr(S()),repr(F()), str(s), f==frozenset([1,2]), hash(f)==hash(frozenset([1,2])), s=={1,2}, {1,2}==s, s==f, f==s, {1,2}<=s, s<{1,2,3})
t=s; s|={4}; print(t is s, s); g=f; g|={4}; print(type(g))
try: hash(s)
except TypeError as e: print(e)
print(type(frozenset(f)), F(f) is f, isinstance(s, set), isinstance(f, frozenset), isinstance(f, set), isinstance(s, (int, frozenset)), issubclass(S, set), issubclass(F, set))
class I(set):
    def __init__(self, x): self.x=x
print(I([1]), I([1]).x)
class G(frozenset):
    def __init__(self, x): self.x = 1
print(G([1, 2]), G([1]).x)
class N(set):
    def add(self, x): print("add", x); super().add(x)
    def __contains__(self, x): return True
n=N([1]); n.add(2); print(5 in n, n, sorted(n), len(n)); n.update([3]); print(n); print({3} <= n, {9} <= n, n.issuperset([9]))
try: [F()][0].add(1)
except AttributeError as e: print(e)
for k in (lambda: s+1, lambda: s|[1], lambda: [1]|s, lambda: s<[1], lambda: S(1), lambda: s.remove(77)):
    try: k()
    except (TypeError, KeyError) as e: print(type(e).__name__, e)
d = {f: 1}; print(d[frozenset([1, 2])], frozenset([2, 1]) in d, f in {frozenset([1, 2])})
print(set(s), list(s), bool(S()), bool(s), s.pop() in (1, 2, 4), {*s} == s, s.isdisjoint([9]), max(f), sum(f))
def tag(x):
    if isinstance(x, set): return "set"
    if isinstance(x, frozenset): return "frozenset"
    return "no"
print([tag(x) for x in (s, f, {1}, frozenset(), [1], n)])
set.add(s, 50); print(50 in s, set.union(s, [60]) >= {50, 60}); s.clear(); print(s, s == set())
class Tree(S):
    kind = "t"
    def total(self): return sum(self)
u = Tree(range(4)); u.discard(0); u.discard(9); print(u, u.total(), u.kind, len(u), [x for x in u])
u &= {1, 2}; u ^= {9}; u -= {1}; print(u, type(u).__name__)
u.intersection_update([2]); u.difference_update([5]); u.symmetric_difference_update([2, 3]); print(u)
class Holds:
    def __init__(self): self.s = None
    def __repr__(self): return repr(self.s)
h = Holds(); h.s = S([h]); print(h.s, h)
s = S([frozenset("ab"), 1]); print(S("ab") in s, S("a") in s); s.remove(S("ab")); s.discard(S("q")); print(s)
class L(list): pass
l = L([1, 2, 3, 4]); print(l[1:3], type(l[1:3]), l[::-1], l[:]); l[1:3] = [9]; print(l); del l[:1]; print(l)
