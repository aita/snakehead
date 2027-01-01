# SPDX-License-Identifier: MIT
# snakehead: mode=python
from collections.abc import MutableMapping, Sequence, Mapping, Set, MutableSequence, Iterator
import collections.abc as cabc
import collections
class Low(MutableMapping):
    def __init__(self, *a, **k):
        self.d = {}
        self.update(*a, **k)
    def __getitem__(self, k): return self.d[k.lower()]
    def __setitem__(self, k, v): self.d[k.lower()] = v
    def __delitem__(self, k): del self.d[k.lower()]
    def __iter__(self): return iter(self.d)
    def __len__(self): return len(self.d)
m = Low({"A": 1}, Bc=2)
m["Z"] = 3
print(dict(m), "a" in m, "Q" in m, m.get("q"), m.get("A"), m.pop("z"), m.pop("z", 5), sorted(m.items()), list(m.values()), len(m))
print(m.setdefault("n", []), m == {"a": 1, "bc": 2, "n": []}, isinstance(m, Mapping), isinstance(m, cabc.MutableMapping), isinstance(m, dict), isinstance(m, Sequence))
m.clear(); print(len(m), list(m.keys()))
class S(Sequence):
    def __init__(self, n): self.n = n
    def __len__(self): return self.n
    def __getitem__(self, i):
        if i >= self.n: raise IndexError(i)
        return i * i
s = S(4)
print(list(s), 9 in s, 8 in s, s.index(4), s.count(1), isinstance(s, Sequence), isinstance(s, Iterator), isinstance(s, cabc.Hashable), list(reversed(s)))
class It(Iterator):
    def __init__(self): self.i = 0
    def __next__(self):
        self.i += 1
        if self.i > 3: raise StopIteration
        return self.i
print(list(It()), isinstance(It(), cabc.Iterable))
def flat(x):
    if isinstance(x, cabc.Iterable) and not isinstance(x, (str, bytes)):
        for y in x: yield from flat(y)
    else: yield x
print(list(flat([1, [2, "ab", (3, {4: 5})]])))
def kind(x: Mapping[str, int] | None) -> "Mapping":
    return x
print(kind({}))
print(isinstance(collections.OrderedDict(), MutableMapping), isinstance(collections.deque(), MutableSequence))
