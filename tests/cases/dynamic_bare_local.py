# snakehead: mode=python
"""A local's hint without a value: `a: int` leaves it unbound, `(a): int` declares nothing."""

a = 5


def outside():
    (a): int
    return a


def never():
    a: int
    try:
        print(a)
    except UnboundLocalError as e:
        print(e)


def sometimes(c):
    n: int
    s: str
    l: list[int]
    if c:
        n = 1
        s = "a"
        l = [n]
    for read in [lambda: n, lambda: s, lambda: l]:
        try:
            print(read())
        except NameError as e:
            print(type(e).__name__)
    try:
        print(n, s, l)
    except UnboundLocalError as e:
        print(e)


def hint_only():
    x: int
    return 1


print(outside())
never()
sometimes(True)
sometimes(False)
print(hint_only())
