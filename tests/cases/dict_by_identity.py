# SPDX-License-Identifier: MIT
# A dict of objects that hash by identity: its order, its merges and its keys after many are gone
class Node:
    def __init__(self, n: int) -> None:
        self.n = n


class Leaf(Node):
    pass


def fill(d: dict[Node, int], n: int) -> list[Node]:
    ns: list[Node] = [Leaf(i) if i % 3 == 0 else Node(i) for i in range(n)]
    for x in ns:
        d[x] = x.n
    return ns


d: dict[Node, int] = {}
kept = fill(d, 900)
for i in range(0, 900, 2):
    del d[kept[i]]
print(len(d), sum(d.values()), [k.n for k in d][:5], kept[0] in d, kept[1] in d)
kept = kept[1::2]
for _ in range(20):   # (cells of the ones let go are used again)
    more: dict[Node, int] = {}
    fill(more, 150)
    assert all(k not in d for k in more)
print(all(d[k] == k.n for k in kept), d.get(Node(1)), d.pop(kept[0]), d.pop(Node(3), -1))
e = dict(d)
e.update({kept[5]: -5, kept[0]: 0})
print(e == d, len(e), e[kept[5]], list(e)[-1] is kept[0], (d | e)[kept[0]])
seen = {kept[1], kept[2], kept[1]}
print(len(seen), kept[2] in seen, kept[4] in seen)
print({k: k.n for k in kept[:4]}.popitem()[1], id(kept[1]) == id(kept[1]), id(kept[1]) != id(kept[2]), id(kept[1]) > 0)
try:
    d[Node(9)]
except KeyError as err:
    print(type(err).__name__, len(err.args))
