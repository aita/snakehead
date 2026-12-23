"""An assignment whose value reads the local it assigns, after part of the value is known; and
one that raises there, which leaves the local as it was."""


def no() -> bool:
    return False


def bad(text: str) -> bool:
    raise ValueError(text)


def reads(r: bool, n: int, x: int | None) -> None:
    r = no() or r
    print(r)
    r = not no() and r
    print(r)
    r = no() or no() or r
    print(r)
    r = (no() or r) if n > 3 else (no() and r)
    print(r)
    r = not (no() or r)
    print(r)
    r = not (no() or r)
    print(r)
    n = (n if no() else n + 1) if r else n
    print(n)
    r = 0 < n < 5 or r
    print(r)
    r = 9 < n < 5 or r
    print(r)
    r = 1 < n < (99 if r else 0)
    print(r)
    x = x if x is not None and no() else n
    print(x)
    t = (no() or r, r)
    print(t)


def raises() -> None:
    r = True
    try:
        r = no() or bad("or")
    except ValueError as e:
        print(r, e)
    s = False
    try:
        s = not no() and bad("and")
    except ValueError as e:
        print(s, e)
    i = 3
    try:
        s = 1 < i < (int(bad("chain")))
    except ValueError as e:
        print(s, e)


def nested(r: bool, s: bool, n: int) -> None:
    r = (no() or r) and s
    print(r)
    r = (not no() and r) or s
    print(r)
    r = (0 < n < 9 and r) == s
    print(r)
    m = n
    m = int(no() or m > 3)
    print(m)
    n = int(0 < n < 5 < n + 3)
    print(n)
    f = 2.5
    f = float(no() or f > 3.0)
    print(f)
    t = "a"
    t = str(no() or t == "a")
    print(t)


def raised(r: bool, n: int) -> None:
    try:
        n = int(r or bad("1"))
    except ValueError as e:
        print(n, e)
    try:
        r = (r or bad("2")) and no()
    except ValueError as e:
        print(r, e)
    x: int | None = 5
    try:
        x = int(bad("3")) if n else None
    except ValueError as e:
        print(x, e)


reads(True, 7, None)
raises()
g = True
g = no() or g
print(g)
nested(True, True, 4)
nested(False, True, 7)
raised(False, 9)
