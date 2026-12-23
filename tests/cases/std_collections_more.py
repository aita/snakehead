"""collections: |= and an alias, popitem of many items, objects that hold themselves, a
default_factory assigned again, the classes compared with one another, + and - of a Counter."""

from collections import Counter, OrderedDict, defaultdict, deque
from collections.abc import Callable
from dataclasses import dataclass


@dataclass
class N:
    c: "deque[N]"


class M:
    def __init__(self) -> None:
        self.q: deque[M] = deque(maxlen=2)
        self.d: defaultdict[str, M] = defaultdict(None)
        self.o: OrderedDict[str, M] = OrderedDict()
        self.which = 0

    def __repr__(self) -> str:
        if self.which == 0:
            return f"M({self.q!r})"
        if self.which == 1:
            return f"M({self.d!r})"
        return f"M({self.o!r})"


class Tree[T]:
    def __init__(self, v: T, kids: "list[Tree[T]]") -> None:
        self.v = v
        self.kids = kids

    def __repr__(self) -> str:
        return f"Tree({self.v!r}, {self.kids!r})"


def one() -> int:
    return 1


def main() -> None:
    d: defaultdict[str, int] = defaultdict(int, {"a": 1})
    alias = d
    d |= {"b": 2}
    d |= defaultdict(int, {"c": 3})
    print(alias, alias is d, d | {"z": 26}, d | OrderedDict(y=25))
    o = OrderedDict(a=1)
    same = o
    o |= {"b": 2}
    o |= Counter("b")
    print(same, same is o, o | {"q": 1})
    held = [d]
    held[0] |= {"e": 5}
    print(d)

    c: Counter[int] = Counter()
    for i in range(40000):
        c[i] = i
    total = 0
    while c:
        total += c.popitem()[1]
    print(total, len(c))
    f: defaultdict[int, int] = defaultdict(int)
    for i in range(1000):
        f[i] += i
    while len(f) > 3:
        f.popitem()
    f[7] = 7
    f[2000] = 1
    print(f, f.popitem(), 7 in f, 2000 in f, 999 in f)
    # a stack: pushes and pops in turn
    plain: dict[str, int] = {}
    for i in range(3000):
        plain[f"k{i % 50}"] = i
        if i % 3 != 0:
            plain.popitem()
    print(len(plain), list(plain.items())[-3:], plain.popitem())
    del plain["k6"]
    print(list(plain)[:4], "k6" in plain, "k0" in plain)
    try:
        dict_of: dict[tuple[int, int], int] = {(1, 2): 3, (3, 4): 5}
        print(dict_of.popitem(), dict_of.popitem())
        print(dict_of.popitem())
    except KeyError as e:
        print("KeyError", e)

    print(N(deque()), N(deque([N(deque())])))
    print(Tree(1, [Tree(2, [])]))
    m = M()
    m.q.append(m)
    m.d["m"] = m
    m.o["m"] = m
    print(m.q)
    m.which = 1
    print(m.d)
    m.which = 2
    print(m.o)

    d.default_factory = None
    print(d)
    d.default_factory = int
    print(d, d["new"])
    other: defaultdict[str, int] = defaultdict(d.default_factory)
    print(other)
    d.default_factory = one
    made: Callable[[], int] | None = d.default_factory
    print(made is None, d["newer"])
    d.default_factory = other.default_factory
    print(d, d.copy())

    x = Counter(a=2, b=-3, c=0)
    print(+x, -x, x)
    print(OrderedDict(a=1) == Counter(a=1), Counter(a=1) == OrderedDict(a=2), Counter(a=1) != defaultdict(int, a=1))


main()
