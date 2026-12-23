log: list[str] = []


def note(s: str) -> str:
    log.append(s)
    return s


def bad() -> int:
    log.append("bad")
    raise KeyError("k")


def f(k: int, n: int, z: int) -> str:
    if k == 0:
        return f"{n}{note('b')}"
    if k == 1:
        return f"{note('a')}{n + 1}{bad()}"
    if k == 2:
        return f"{n}{1 // z}"
    if k == 3:
        return f"{[n]}{bad()}"
    if k == 4:
        return f"{1 // z}{n}"
    if k == 5:
        return "{}{}".format(n, bad())
    if k == 6:
        return f"{n:>5}{bad()}"
    if k == 7:
        return f"{(n, 1)!r}{note('c')}{n}"
    return f"{n}{z}"


for big in (3, 10**5000):
    for k in range(9):
        log.clear()
        try:
            print(k, f(k, big, 0), log)
        except (ValueError, KeyError, ZeroDivisionError) as e:
            print(k, type(e).__name__, str(e)[:20], log)
