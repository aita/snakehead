"""Assignment targets: unpacking into fields, items and nested tuples, as statements, as
for loop targets and in comprehensions; chained assignment (`a = b = v`, the value evaluated
once, the targets assigned from left to right)."""


class Body:
    def __init__(self, x: float, y: float) -> None:
        self.x, self.y = x, y
        self.vx = self.vy = 0.0
        self.hits = 0

    def push(self, d: tuple[float, float]) -> None:
        self.vx, self.vy = d
        self.x, self.y = self.x + self.vx, self.y + self.vy


def pairs() -> list[tuple[int, tuple[str, float]]]:
    return [(1, ("a", 0.5)), (2, ("b", 1.5))]


def noted(calls: list[str], s: str, v: int) -> int:
    calls.append(s)
    return v


def scoped() -> None:
    # a comprehension's targets, nested ones too, are its own: never the function's locals
    n = 100
    out = [n * f for n, (s, f) in pairs()]
    print("outer", out, n)
    label = "outer"
    print([s for label, (s, _) in pairs()], label)


def main() -> None:
    b = Body(1.0, 2.0)
    b.push((0.5, -0.5))
    print(b.x, b.y, b.vx, b.vy)
    # a swap: both values first, then each item
    xs = [3, 1, 2]
    i, j = 0, 2
    xs[i], xs[j] = xs[j], xs[i]
    print(xs)
    # the targets' own operands are evaluated when each is assigned
    xs[xs[0] - 1], xs[0] = 9, 1
    print(xs)
    a, (s, f) = 1, ("s", 2.5)
    print(a, s, f)
    a, (b.hits, (xs[2], f)) = 2, (3, (4, 0.25))
    print(a, b.hits, xs, f)
    [u, v] = 4, 5
    print(u, v)
    d = {"k": 0}
    d["k"], u = u, d["k"]
    print(d, u)
    for n, (s, f) in pairs():
        print(n, s, f)
    for [n, (s, f)] in pairs():
        print(n + 1, s)
    print([n * f for n, (s, f) in pairs()])
    print({s: n for n, (s, _) in pairs()})
    # chained
    calls: list[str] = []
    q = r = "same"
    print(q, r)
    m = k = noted(calls, "once", len(xs))
    print(m, k, calls)
    b.hits = xs[1] = noted(calls, "again", 7)
    print(b.hits, xs, calls)
    t1 = t2 = (1, 2)
    print(t1, t2)
    scoped()


if __name__ == "__main__":
    main()
