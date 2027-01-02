# snakehead: mode=python
"""A generator expression kept as a value reads the variables around it as it runs, not as they were
when it was made; its first iterable is taken when it is made."""

n = 1
top = (x + n for x in [1, 2])
n = 100
print(list(top))


def after():
    n = 1
    xs = [1, 2]
    g = (x + n for x in xs)
    n = 100
    xs = [5, 6, 7]
    print(list(g))


def step():
    n = 1
    g = (x * n for x in range(5))
    out = []
    for v in g:
        out.append(v)
        n += 1
    print(out, n)


def parameter(a, b):
    g = (x + a + b for x in [1, 2])
    a = 10
    print(list(g))


def by_nonlocal():
    n = 1

    def bump():
        nonlocal n
        n += 1
        return n

    g = (x + n for x in [10, 20, 30])
    print(next(g), bump(), next(g), bump(), next(g))
    h = (n * 100 + bump() + n for _ in range(3))
    print(list(h), n)


def loop():
    gs = []
    for i in range(3):
        k = i * 10
        gs.append((x + i + k for x in [1, 2]))
    print([list(g) for g in gs])


def clauses():
    lo = 0
    m = 2
    g = ((i, j) for i in range(6) if i > lo for j in range(m) if j != lo)
    lo = 3
    m = 4
    print(list(g))


def inside():
    n = 1
    g = (
        [x + n for x in range(k)] + [(lambda n: n)(5), (lambda y: y + n)(k)]
        for k in [1, 2]
    )
    h = (sum(x * n for x in range(k)) for k in [3, 4])
    p = (dict(n=n, m=k) for k in [1])
    n = 7
    print(list(g), list(h), list(p))


def nested():
    n = 1
    g = (tuple(x + n + k for x in [1, 2]) for k in [10, 20])
    n = 3
    print(list(g))


def later():
    g = (x + late for x in [1])
    late = 5
    print(list(g))


def unpacked():
    a, b = 1, 2
    g = (x + a * b for x in [0])
    a, b = 3, 4
    print(list(g))


def used_at_once():
    print(
        [tuple(x + i for x in [1, 2]) for i in range(3)],
        {i: sum(x * i for x in [1, 2]) for i in range(3)},
    )
    print([y for i in range(2) for y in (x + i for x in [1, 2])])


class C:
    def __init__(self, n):
        self.n = n

    def go(self, k):
        g = (x + self.n + k for x in [1, 2])
        self.n = 50
        k = 500
        return list(g)


def exhausted():
    n = 1
    g = (x + n for x in [1])
    print(next(g), next(g, "end"))
    n = 2
    print(next(g, "end"))


def made(n):
    return (x + n for x in [1, 2])


after()
step()
parameter(1, 2)
by_nonlocal()
loop()
clauses()
inside()
nested()
later()
unpacked()
used_at_once()
print(C(1).go(2))
exhausted()
print(list(made(1)), list(made(2)))


def generator(k):
    n = 1
    g = (x + n for x in [1, 2])
    n = 100
    yield list(g)
    h = (x + n + k for x in [1, 2])
    n = 7
    yield list(h)


def handler():
    try:
        raise ValueError("a")
    except ValueError as e:
        g = (str(e) + x for x in "bc")
        print(list(g))
    n = 3
    for q in (n + x for x in [1, 2]):
        n = 9
        print(q)


print(list(generator(1)))
handler()
