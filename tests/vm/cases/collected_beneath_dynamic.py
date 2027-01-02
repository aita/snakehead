# snakehead: mode=python
"""collected_beneath.py's in dynamic code: with __iter__ beneath zip(), map() and filter(), sets, unpacking and calls."""


def churn(n):
    t = 0
    for i in range(n):
        t += len(str(i) + "x") + len([i, i])
    return t


class Many:
    def __init__(self, n):
        self.n = n

    def __iter__(self):
        churn(12)
        return iter(["item " + str(self.n) + "." + str(i) for i in range(4)])

    def __len__(self):
        churn(3)
        return 4

    def __repr__(self):
        churn(3)
        return "Many" + str(self.n)

    def __getitem__(self, i):
        churn(3)
        return "got " + str(i)

    def __add__(self, other):
        churn(3)
        return Many(self.n + other.n)

    def __format__(self, spec):
        churn(3)
        return spec + str(self.n)

    def __call__(self, *args, **kw):
        churn(5)
        return (args, kw)


class Key:
    def __init__(self, k):
        self.k = k

    def __eq__(self, other):
        churn(6)
        return isinstance(other, Key) and self.k == other.k

    def __hash__(self):
        churn(4)
        return self.k % 5

    def __repr__(self):
        churn(2)
        return "Key" + str(self.k)

    def __lt__(self, other):
        churn(2)
        return self.k < other.k


def joined(a, b, c):
    churn(4)
    return a + "|" + b + "|" + c


def longer(x):
    churn(3)
    return len(x) > 7


def dropped(log, n):
    held = ["held " + str(n)]
    try:
        yield held[0]
        yield held
    finally:
        churn(6)
        log.append(held[0] + " done")


def take(log, n):
    for x in dropped(log, n):
        return x


def wide(a, b=2, *rest, c=3, **more):
    churn(3)
    return (a, b, rest, c, sorted(more.items()))


log = []
for t in range(12):
    print([joined(*x) for x in zip(Many(t), Many(t + 1), Many(t + 2))][3], list(map(joined, Many(1), Many(2), Many(t)))[t % 4])
    print(list(filter(longer, Many(t)))[:2], [(i, x) for i, x in enumerate(Many(t))][-1])
    a, *b = Many(t)
    print(a, b, [*Many(1), *Many(t)][5], {**{"a" + str(t): Many(t)}, "b": 1})
    print(wide(*Many(t), **{"k" + str(i): "v" + str(i + t) for i in range(20)})[4][t])
    s = {Key(i) for i in range(t + 9)}
    s |= {Key(i) for i in range(t, t + 5)}
    print(len(s), Key(t) in s, len(s - {Key(1), Key(2)}), len(s & {Key(3), Key(400)}), sorted(s)[:2])
    d = {Key(i): "v" + str(i) for i in range(t + 9)}
    d[Key(t)] = "new" + str(t)
    print(d[Key(t)], d.get(Key(999)), [Key(1), "x"] == [Key(1), "x"], (Key(2), t) in {(Key(2), t): 1}, d == dict(d))
    print(Many(t)[t], Many(t) + Many(1), f"{Many(t):f}", str([Many(t), {t: Many(3)}]), Many(t)(t, k="k" + str(t)))
    print(sorted([Key(3), Key(1), Key(2)], key=lambda k: "s" + str(-k.k)), max(Key(5), Key(t)), "-".join(str(x) for x in Many(t)))
    print(take(log, t))
churn(400)
print(len(log), log[:2], log[-1])
