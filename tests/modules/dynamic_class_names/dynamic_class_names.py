# snakehead: mode=python
# What the errors call a standard class (datetime.date, collections.deque), and values that standard functions take of any type.
import statistics, copy, dataclasses
from datetime import date, datetime, timedelta
from decimal import Decimal
from fractions import Fraction
from string import Template
from collections import Counter, defaultdict, deque, OrderedDict
def t(f, *a):
    try: print(f(*a))
    except Exception as e: print(type(e).__name__, e)
class S:
    def only(self, x, **kw): yield x, kw
    def f(self, x, **kw): return x
s = S()
d, td, D, F = date(2024, 1, 2), timedelta(2), Decimal("1.5"), Fraction(1, 2)
t(lambda: list(s.only(1, x=2))); t(lambda: s.f(1, x=2)); t(lambda: list(s.only(y=2))); t(lambda: list(s.only(1, 2)))
t(statistics.mode, [[1], [1]]); t(statistics.multimode, [[1]]); t(statistics.mode, [{1}, 2])
for x in (d, td, D, F, deque([1]), defaultdict(int), OrderedDict(), datetime(2024, 1, 1)):
    t(lambda: divmod(x, "a")); t(lambda: "s" + x); t(lambda: int(x)); t(lambda: float(x)); t(lambda: len(x) if not isinstance(x, (dict, deque)) else 0)
    t(lambda: [1] + x); t(lambda: x()); t(lambda: -x); t(lambda: x.zz); t(lambda: b"a" + x); t(lambda: (1,) + x); t(lambda: [1][x]); t(lambda: list(x) if not isinstance(x, (dict, deque)) else 0); t(lambda: "a".join(x) if not isinstance(x, (dict, deque)) else 0)
    t(lambda: True * x); t(lambda: True + x); t(lambda: x * True); t(lambda: sum([x, "a"]))
t(Template("$who").substitute, None); t(Template("$who").substitute, 5); t(Template("$who").safe_substitute, None); t(Template("x").substitute, None); t(Template("$a $b").substitute, {"a": 1})
print(list(map(Fraction, [Decimal("0.25"), 1, "2/3", 0.5])))
@dataclasses.dataclass
class DC: x: object
for v in (Counter("aab"), defaultdict(list, {"a": [1]}), OrderedDict(a=1), {"k": DC(1)}, deque([1]), (1, [DC(2)])): t(dataclasses.asdict, DC(v)); t(dataclasses.astuple, DC(v))
