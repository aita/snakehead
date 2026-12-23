"""The collections classes as programs use them: `import collections` and `from collections import`,
as parameters, fields, module variables and inside one another."""

from collections import Counter, OrderedDict, defaultdict, deque

import collections


class Node:
    def __init__(self, name: str) -> None:
        self.name = name
        self.kids: deque[Node] = deque()

    def __repr__(self) -> str:
        return f"Node({self.name}, {self.kids})"


def bfs(g: dict[str, list[str]], start: str) -> list[str]:
    seen = {start}
    out: list[str] = []
    q = deque([start])
    while q:
        n = q.popleft()
        out.append(n)
        for m in g[n]:
            if m not in seen:
                seen.add(m)
                q.append(m)
    return out


def total(q: collections.deque[int]) -> int:
    return sum(q)


def drain(q: deque[tuple[int, str]]) -> None:
    while len(q) > 0:
        i, s = q.popleft()
        print(i, s)


HISTORY: deque[str] = deque(maxlen=3)


def remember(s: str) -> None:
    HISTORY.append(s)


for w in "one two three four".split():
    remember(w)
print(HISTORY, len(HISTORY))
print(bfs({"a": ["b", "c"], "b": ["d"], "c": ["d"], "d": []}, "a"))
print(total(deque([1, 2, 3])))
drain(deque([(1, "x"), (2, "y")]))
n = Node("root")
n.kids.append(Node("kid"))
print(n, n.kids[0].name)
opt: deque[int | None] = deque([1, None, 2])
print(opt, None in opt, opt.index(None), opt.pop(), opt.pop())
fl = deque([1.5, 2.0])
fl.append(3.25)
print(fl, sum(fl, 0.0))
inv: OrderedDict[str, Counter[str]] = OrderedDict()
inv["x"] = Counter("aab")
print(inv, inv["x"]["a"])
idx: defaultdict[str, deque[str]] = defaultdict(lambda: deque(maxlen=2))
for w in ["ab", "ac", "ad", "bb"]:
    idx[w[0]].append(w)
print(dict(idx))
if HISTORY:
    a, b = HISTORY[0], HISTORY[-1]
    print(a, b)
gen = iter([3, 4])
print(deque(gen), deque(HISTORY), deque(sorted(HISTORY)), deque(reversed(HISTORY)))
