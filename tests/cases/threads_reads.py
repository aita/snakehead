"""xs[i], len(xs) and a loop over a list take no lock (docs/design/threads-gc.md, section 10): three threads
read lists at random while one changes them in each way there is. Whatever a read gives was in the list whole."""

from threading import Event, Thread


class Node:
    def __init__(self, v: int) -> None:
        self.v = v
        self.twice = 2 * v


class Lists:
    def __init__(self) -> None:
        self.small: list[int] = []
        self.big: list[int] = []
        self.floats: list[float] = []
        self.texts: list[str] = []
        self.nodes: list[Node] = []
        self.pairs: list[tuple[int, int]] = []
        self.inner: list[list[int]] = []


BIG = 1 << 80
ALL = Lists()
DONE = Event()


class Random:
    def __init__(self, seed: int) -> None:
        self.s = seed

    def below(self, n: int) -> int:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return (self.s >> 8) % n


def one[T](xs: list[T], make: list[T], r: Random) -> None:
    """A change of xs, which stays a list of 40 to 400 of what `make` has."""
    k = r.below(16)
    x = make[r.below(len(make))]
    n = len(xs)
    if n < 40:
        xs.extend(make)
    elif n > 400:
        del xs[60:]
    elif k == 0:
        xs.append(x)
    elif k == 1:
        xs.pop()
    elif k == 2:
        xs.pop(r.below(n))
    elif k == 3:
        xs.insert(r.below(n), x)
    elif k == 4:
        del xs[r.below(n)]
    elif k == 5:
        xs[r.below(n)] = x
    elif k == 6:
        xs.reverse()
    elif k == 7:
        xs[:] = make
    elif k == 8:
        a = r.below(n - 20)
        xs[a : a + 20] = make[:10]
    elif k == 9:
        xs[0:20:2] = make[:10]
    elif k == 10:
        del xs[::3]
    elif k == 11:
        xs.clear()
        xs.extend(make)
    elif k == 12:
        xs *= 2
    elif k == 13:
        xs += make[:5]
    else:
        xs[r.below(n)] = xs[r.below(n)]


def write(rounds: int) -> None:
    small = [7 * i for i in range(50)]
    big = [BIG + 7 * i for i in range(50)]
    floats = [i + 0.5 for i in range(50)]
    texts = [f"{i}:{i}" for i in range(50)]
    nodes = [Node(i) for i in range(50)]
    pairs = [(i, 3 * i) for i in range(50)]
    inner = [[i, i + 1] for i in range(50)]
    r = Random(99)
    for k in range(rounds):
        one(ALL.small, small, r)
        one(ALL.big, big, r)
        one(ALL.floats, floats, r)
        one(ALL.texts, texts, r)
        one(ALL.nodes, nodes, r)
        one(ALL.pairs, pairs, r)
        one(ALL.inner, inner, r)
        if k % 20 == 0:
            ALL.small.sort()
            ALL.big.sort(reverse=True)
            ALL.texts.sort()
            ALL.floats.sort()
            ALL.nodes.sort(key=lambda n: -n.v)
            nodes = [Node(i + k) for i in range(50)]
            big = [BIG + 7 * (i + k) for i in range(50)]
    DONE.set()


def read(seed: int, bad: list[str]) -> None:
    r = Random(seed)
    reads = 0
    while reads < 200 or not DONE.is_set():
        reads += 1
        try:
            i = r.below(120) - 40
            if ALL.small[i] % 7 != 0:
                bad.append("small")
            if (ALL.big[i] - BIG) % 7 != 0:
                bad.append("big")
            f = ALL.floats[i]
            if f - int(f) != 0.5:
                bad.append("float")
            a = ALL.texts[i].split(":")
            if len(a) != 2 or a[0] != a[1]:
                bad.append("text")
            n = ALL.nodes[i]
            if n.twice != 2 * n.v:
                bad.append("node")
            p, q = ALL.pairs[i]
            if q != 3 * p:
                bad.append("pair")
            xs = ALL.inner[i]
            if xs[1] != xs[0] + 1:
                bad.append("inner")
        except IndexError:
            pass
        if len(ALL.nodes) > 900 or len(ALL.big) > 900:
            bad.append("length")
        if reads % 16 == 0:
            for n in ALL.nodes:
                if n.twice != 2 * n.v:
                    bad.append("node of a loop")
            for b in ALL.big:
                if (b - BIG) % 7 != 0:
                    bad.append("big of a loop")
            for k, s in enumerate(ALL.texts):
                if ":" not in s or k > 900:
                    bad.append("text of a loop")


def main() -> None:
    bads: list[list[str]] = [[] for _ in range(3)]
    ts = [Thread(target=read, args=(i + 1, bad)) for i, bad in enumerate(bads)]
    ts.append(Thread(target=write, args=(600,)))
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    for bad in bads:
        print(len(bad), bad[:3])


if __name__ == "__main__":
    main()
