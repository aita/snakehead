from dataclasses import dataclass
from collections.abc import Iterator

BIG = 10**5000
log: list[str] = []


@dataclass
class D:
    n: int
    xs: list[int]


class W:
    def __enter__(self) -> int:
        return 1

    def __exit__(self, t: object, v: object, tb: object) -> None:
        log.append("exit")


def note(s: str) -> str:
    log.append(s)
    return s


def direct(n: int) -> str:
    try:
        s = str(n)
        return s
    except ValueError:
        return "caught"
    finally:
        log.append("fin")


def through(n: int) -> str:
    with W():
        return f"{note('a')} {n} {note('b')}"


def order(n: int) -> None:
    print(note("p1"), f"{n}", note("p2"))


def joined(xs: list[int]) -> str:
    return ",".join([str(x) for x in xs])


def gen(n: int) -> Iterator[str]:
    try:
        yield "first"
        yield str(n)
        yield "never"
    finally:
        log.append("gen")


def run(k: int, n: int) -> None:
    if k == 0:
        print(n)
    elif k == 1:
        print(f"<{n}>{n + 1}")
    elif k == 2:
        s = joined([1, n, 2])
        print("after", len(s))
    elif k == 3:
        s = str([1, n])
        print("after", len(s))
    elif k == 4:
        s = repr(D(n, []))
        print("after", len(s))
    elif k == 5:
        s = f"{D(1, [n])} {(n, 1)} {[{'a': n}]}"
        print("after", len(s))
    elif k == 6:
        s = through(n)
        print("after", len(s))
    elif k == 7:
        order(n)
        print("after")
    elif k == 8:
        for g in gen(n):
            log.append(g)
        print("after")
    elif k == 9:
        s = "{}".format(n)
        print("after", len(s))
    elif k == 10:
        s = max([str(n), "a"], key=lambda x: len(x))
        print("after", len(s))
    elif k == 11:
        s = f"{n:d}"
        print("after", len(s))


print(direct(BIG), direct(5), log)
for k in range(12):
    log.clear()
    try:
        run(k, BIG)
    except ValueError as e:
        print(k, str(e)[:22], log)
    run(k, 7)
print(direct(BIG))
