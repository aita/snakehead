from base import Repo, group
from types1 import Key, Kind, Row
import types1


class Rows(Repo[Key, Row]):
    def key(self, v: Row) -> Key:
        return v.key


class Names(Repo[str, int]):
    def key(self, v: int) -> str:
        return "n" * v


r = Rows()
for i, k in enumerate([Kind.A, Kind.B, Kind.A]):
    r.put(Row(Key(k, i), i / 2))
print(
    r.find(types1.Key(Kind.B, 1), Row(Key(Kind.A, 9))),
    r.find(Key(Kind.B, 7), Row(Key(Kind.A, 9))).w,
)
print(list(r.items())[0], [x.w for x in r.pick(lambda v: v.w > 0.2)])
n = Names()
print(n.put(3), n.find("nnn", 0), list(n.items()))
g = group(list(r.d.values()), lambda v: v.key.k)
print({k.name: len(v) for k, v in g.items()}, group([1, 2, 3], lambda x: x % 2 == 0))
