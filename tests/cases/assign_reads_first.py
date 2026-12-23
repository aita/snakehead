# An assignment evaluates its whole value before the variable changes: p = q and p reads the old
# p, and one that raises leaves it.
def bad(x: bool) -> bool:
    if x:
        raise ValueError("bad")
    return x


def ops(p: bool, q: bool, n: int, s: str) -> None:
    a = p
    a = q and a
    print(a)
    a = p
    a = q or a
    print(a)
    a = p
    a = not q and (a or q)
    print(a)
    a = p
    try:
        a = not a and bad(not a)
    except ValueError:
        pass
    print(a)
    a = p
    try:
        a = q or bad(not q)
    except ValueError:
        pass
    print(a)
    a = p
    a = (q and a) if n > 1 else (q or a)
    print(a)
    m = n
    m = 7 if m < 0 else m * m
    print(m)
    c = p
    try:
        c = n < 5 < 10 // (n - 1)
    except ZeroDivisionError:
        pass
    print(c)
    c = p
    c = n < 5 < (10 if c else 3)
    print(c)
    c = p
    c = n in [1, 2] and n in [2, 3] and c
    print(c)
    xs = [1, 2]
    xs = [len(xs), len(xs)] + xs
    print(xs)
    u = (1, n)
    u = (u[1], u[0])
    print(u)
    o: int | None = n
    o = None if o is None else o + 1
    print(o)
    for a in [q and a, a]:
        print(a)


for p in [False, True]:
    for q in [False, True]:
        for n in [1, 2]:
            ops(p, q, n, "s")


def divided(p: bool, zero: int) -> None:
    q = p
    try:
        p = 0 / p >= 0
        print(p)
    except ZeroDivisionError as e:
        print(e, p)
    p = q
    try:
        p = zero != 1 > 0 % p
        print(p)
    except ZeroDivisionError as e:
        print(e, p)


divided(False, 0)
divided(True, 0)
