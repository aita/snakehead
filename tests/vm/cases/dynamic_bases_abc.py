# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Classes of collections.abc among several bases."""
from collections.abc import MutableMapping, Mapping
from collections.abc import Sequence, Set, Mapping, Iterable
class Log:
    def log(self): return "log %d" % len(self)
class T(Log, MutableMapping):
    def __init__(self): self.d = {}
    def __getitem__(self, k): return self.d[k]
    def __setitem__(self, k, v): self.d[k] = v
    def __delitem__(self, k): del self.d[k]
    def __iter__(self): return iter(self.d)
    def __len__(self): return len(self.d)
t = T(); t["a"] = 1; t.update(b=2); print(t.log(), t.pop("a"), dict(t.items()), t.get("z", 9), "b" in t, "zz" in t)
print(isinstance(t, Mapping), isinstance(t, Log), t.setdefault("q", 4), list(t.keys()), t == {"b": 2, "q": 4})
class S2(Sequence):
    def __init__(self, x): self.x = x
    def __len__(self): return len(self.x)
    def __getitem__(self, i): return self.x[i]
class Named2:
    name = "n"
    def __repr__(self): return self.name + repr(list(self))
class NS2(Named2, S2): pass
n2 = NS2([1, 2, 1]); print(n2, n2.count(1), n2.index(2), list(reversed(n2)), 2 in n2, isinstance(n2, Sequence), isinstance(n2, S2), isinstance(n2, Named2))
class F2(Named2, Set):
    def __init__(self, x): self.x = list(x)
    def __len__(self): return len(self.x)
    def __iter__(self): return iter(self.x)
    def __contains__(self, v): return v in self.x
f2 = F2([1, 2]); print(f2, f2 <= F2([1, 2, 3]), f2 == F2([2, 1]))
class Lower2(Mapping):
    def __init__(self, d2): self.d = {k.lower(): v for k, v in d2.items()}
    def __getitem__(self, k): return self.d[k.lower()]
    def __iter__(self): return iter(self.d)
    def __len__(self): return len(self.d)
class Deft2:
    def get(self, k, d2=None): return super().get(k, d2 or "none")
class DL2(Deft2, Lower2): pass
d2 = DL2({"A": 1}); print(d2.get("a"), d2.get("B"), "A" in d2, dict(d2), list(d2.items()), isinstance(d2, Mapping), issubclass(DL2, Deft2))
