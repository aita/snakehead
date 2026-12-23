"""d[k], d.get(k), k in d and len(d) of a shared dict take no lock where its keys are ints or strs
(docs/design/threads-gc.md, section 10): three threads look up while one changes the dicts in each way there is."""

from threading import Event, Thread


class Node:
    def __init__(self, v: int) -> None:
        self.v = v
        self.twice = 2 * v


class Dicts:
    def __init__(self) -> None:
        self.numbers: dict[int, int] = {}
        self.big: dict[int, int] = {}
        self.texts: dict[str, str] = {}
        self.nodes: dict[str, Node] = {}
        self.pairs: dict[int, tuple[int, int]] = {}
        self.floats: dict[str, float] = {}
        self.by_pair: dict[tuple[int, int], int] = {}


BIG = 1 << 80
ALL = Dicts()
DONE = Event()


class Random:
    def __init__(self, seed: int) -> None:
        self.s = seed

    def below(self, n: int) -> int:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return (self.s >> 8) % n


def change[K, V](d: dict[K, V], more: dict[K, V], keys: list[K], r: Random) -> None:
    """A change of d, whose key keys[i] always has the value more[keys[i]]."""
    k = r.below(12)
    key = keys[r.below(len(keys))]
    if k < 4:
        d[key] = more[key]
    elif k == 4:
        if key in d:
            del d[key]
    elif k == 5:
        d.pop(key, more[key])
    elif k == 6:
        if len(d) > 0:
            d.popitem()
    elif k == 7:
        d.update(more)
    elif k == 8:
        d.setdefault(key, more[key])
    elif k == 9 and r.below(4) == 0:
        d.clear()
    elif k == 10:
        d |= more
    else:
        for other in keys[:20]:
            if other in d:
                d.pop(other)


def text(i: int) -> str:
    return f"k{i}"


def write(rounds: int) -> None:
    small = [i for i in range(60)]
    names = [text(i) for i in range(60)]
    big = [BIG + i for i in range(60)]
    places = [(i, i + 1) for i in range(60)]
    numbers = {i: 7 * i for i in small}
    larger = {b: BIG + 7 * b for b in big}
    texts = {n: n + ":" + n for n in names}
    nodes = {n: Node(i) for i, n in enumerate(names)}
    pairs = {i: (i, 3 * i) for i in small}
    floats = {n: i + 0.5 for i, n in enumerate(names)}
    by_pair = {p: 5 * p[0] for p in places}
    r = Random(99)
    for k in range(rounds):
        change(ALL.numbers, numbers, small, r)
        change(ALL.big, larger, big, r)
        change(ALL.texts, texts, names, r)
        change(ALL.nodes, nodes, names, r)
        change(ALL.pairs, pairs, small, r)
        change(ALL.floats, floats, names, r)
        change(ALL.by_pair, by_pair, places, r)
        ALL.numbers[1000] = ALL.numbers.get(1000, 0) + 7
        if k % 50 == 0:
            nodes = {n: Node(i + k) for i, n in enumerate(names)}
            names = [text(i) for i in range(60)]
    DONE.set()


def read(seed: int, bad: list[str]) -> None:
    r = Random(seed)
    reads = 0
    while reads < 200 or not DONE.is_set():
        reads += 1
        i = r.below(80)
        name = text(i)
        if ALL.numbers.get(i, 7 * i) != 7 * i:
            bad.append("number")
        if ALL.numbers.get(1000, 0) % 7 != 0:
            bad.append("counted")
        b = ALL.big.get(BIG + i)
        if b is not None and b != BIG + 7 * (BIG + i):
            bad.append("big")
        t = ALL.texts.get(name)
        if t is not None and t != name + ":" + name:
            bad.append("text")
        n = ALL.nodes.get(name)
        if n is not None and n.twice != 2 * n.v:
            bad.append("node")
        try:
            p, q = ALL.pairs[i]
            if p != i or q != 3 * i:
                bad.append("pair")
            f = ALL.floats[name]
            if f != i + 0.5:
                bad.append("float")
            if ALL.by_pair[(i, i + 1)] != 5 * i:
                bad.append("by pair")
        except KeyError as e:
            if i < 60 and len(str(e)) == 0:
                bad.append("key")
        if (
            i >= 60
            and (
                i in ALL.numbers
                or name in ALL.texts
                or i in ALL.pairs
                or BIG + i in ALL.big
            )
        ):
            bad.append("absent")
        if len(ALL.numbers) > 61 or len(ALL.nodes) > 60 or len(ALL.by_pair) > 60:
            bad.append("length")


def main() -> None:
    bads: list[list[str]] = [[] for _ in range(3)]
    ts = [Thread(target=read, args=(i + 1, bad)) for i, bad in enumerate(bads)]
    ts.append(Thread(target=write, args=(700,)))
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    for bad in bads:
        print(len(bad), bad[:3])


if __name__ == "__main__":
    main()
