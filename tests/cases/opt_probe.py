"""A dict's value read and stored again under its key (docs/design/hir-opt.md, probe)."""

from dataclasses import dataclass, field


@dataclass
class Tally:
    counts: dict[str, int] = field(default_factory=dict)
    sums: dict[tuple[int, bool], float] = field(default_factory=dict)

    def add(self, w: str, x: float) -> None:
        self.counts[w] = self.counts.get(w, 0) + 1
        self.sums[(len(w), x > 0)] = self.sums.get((len(w), x > 0), -0.0) + x


def counted(ws: list[str]) -> None:
    a: dict[str, int] = {}
    b: dict[str, int] = {}
    c: dict[str, str] = {}
    e: dict[str, int] = {}
    f: dict[str, float] = {}
    for w in ws:
        a[w] = a.get(w, 10) + len(w)
        b[w] = 1 + b.get(w, 0)
        c[w] = c.get(w, "<") + w
        if w in e:
            e[w] += 2
        else:
            e[w] = 2
        if w not in f:
            f[w] = -0.0
        else:
            f[w] += -0.0
    for w in ws[:2]:
        a[w] = a.get("fig", 0) + 1
        b[w + "s"] = b.get(w, 0) + 1
    print(a, b, c, e, f)
    del a["fig"]
    a["fig"] = a.get("fig", 0) + (1 << 70)
    a["fig"] = a.get("fig", 0) + 1
    print(a, list(a))


def paired(ws: list[str]) -> None:
    """Tuple keys: another kind of dict in the VM."""
    n: dict[tuple[int, str], int] = {}
    t: dict[tuple[str, tuple[int, bool]], str] = {}
    for i, w in enumerate(ws):
        key = (i % 2, w)
        n[key] = n.get(key, 5) + 1
        if key in n:
            n[key] += 2
        else:
            n[key] = 2
        t[(w, (i % 2, i > 2))] = t.get((w, (i % 2, i > 2)), "") + w
    print(n, t)


def stepped() -> None:
    d: dict[int, int] = {}

    def turn(k: int) -> int:
        d[k] = 100
        return k

    for k in range(3):
        d[k] = d.get(k, 0) + turn(k)
        d[turn(k)] = d.get(k, 0) + 1
    print(d)
    for k in d:
        d[k] = d.get(k, 0) + 1
    print(d)
    try:
        for k in d:
            d[k + 10] = d.get(k + 10, 0) + 1
    except RuntimeError as e:
        print(e)


def named(k: int) -> dict[int, int]:
    """Assignment expressions of the key and of the operand."""
    d = {1: 10, 2: 20}
    d[k] = d.get(k, 0) + (k := 2)
    d[k] = (k := 1) + d.get(k, 0)
    d[(k := 2)] = d.get(k, 0) + 5
    n = 0
    d[k] = d.get(k, 0) + (n := 7)
    d[n] = d.get(n, 1) + n
    return d


def main() -> None:
    print(named(1), named(2), named(3))
    counted(["fig", "pear", "fig", "apple", "pear", "fig"])
    tally = Tally()
    for w, x in [("a", 0.5), ("bb", -1.5), ("c", 2.0), ("a", -0.0)]:
        tally.add(w, x)
    print(tally)
    paired(["a", "b", "a", "a", "b"])
    stepped()


if __name__ == "__main__":
    main()
