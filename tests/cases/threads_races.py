"""T7: threads that race on the same objects with no lock of their own. Each operation is atomic:
no item is lost by append, pop gives each item once, and a value of several words (a union, a
tuple, a str) is never read torn. The totals are the same under free-threaded and GIL builds."""
from dataclasses import dataclass
from threading import Event, Thread

ROUNDS = 400


class Key:
    """A user's __eq__ and __hash__, which the shared dict calls with no lock held."""

    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Key) and self.n == other.n

    def __hash__(self) -> int:
        return self.n % 7


@dataclass
class Cell:
    value: int | str | None
    pair: tuple[str, int]
    text: str
    link: "Cell | None" = None


def push(xs: list[int], table: dict[Key, int], names: dict[str, list[int]], who: int) -> None:
    for i in range(ROUNDS):
        xs.append(who * ROUNDS + i)
        table[Key(i % 50)] = i % 50
        names.setdefault(f"n{i % 20}", []).append(1)


def take(xs: list[int], got: list[int]) -> None:
    mine: list[int] = []
    while True:
        try:
            mine.append(xs.pop())
        except IndexError:
            break
    got.extend(mine)


def write(c: Cell, who: int, stop: Event) -> None:
    n = 0
    while not stop.is_set():
        n += 1
        c.value = who * 1000 if n % 3 == 0 else None if n % 3 == 1 else f"v{who}"
        c.pair = (f"p{who}", who)
        c.text = f"text {who}" * (n % 3 + 1)
        c.link = Cell(n, (f"q{n}", n), "leaf")


def read(c: Cell, bad: list[str]) -> None:
    for _ in range(ROUNDS * 3):
        v = c.value
        if isinstance(v, str):
            if v not in ("v1", "v2"):
                bad.append(v)
        elif v is not None and v not in (0, 1000, 2000):
            bad.append(str(v))
        s, n = c.pair
        if s != f"p{n}":
            bad.append(f"{s} {n}")
        if not c.text.startswith("text "):
            bad.append(c.text)
        link = c.link
        if link is not None:
            q, m = link.pair
            if q != f"q{m}" or link.value != m or link.text != "leaf":
                bad.append(f"link {q} {m}")


def spin(flag: list[bool], out: list[int]) -> None:
    n = 0
    while not flag[0]:   # (no allocation, no call: the loop's own check lets the collector stop it)
        n += 1
    out.append(1 if n >= 0 else 0)


def churn(n: int) -> int:
    keep: list[list[int]] = []
    for i in range(n):
        keep.append([i, i + 1])
        if len(keep) > 50:
            keep.pop(0)
    return sum(a[0] for a in keep)


def counted() -> None:
    total = 0

    def add(k: int) -> None:
        nonlocal total
        for _ in range(k):
            pass
        total = total * 1 + k

    t = Thread(target=add, args=(5,))
    t.start()
    t.join()
    u = Thread(target=lambda: add(6))
    u.start()
    u.join()
    print("closure", total)


def main() -> None:
    xs: list[int] = []
    table: dict[Key, int] = {}
    names: dict[str, list[int]] = {}
    ts = [Thread(target=push, args=(xs, table, names, w)) for w in range(4)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(len(xs), sum(xs), len(table), sorted(table.values())[:5], sum(len(v) for v in names.values()))
    got: list[int] = []
    ts = [Thread(target=take, args=(xs, got)) for _ in range(4)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(len(got), sorted(got) == [i for i in range(4 * ROUNDS)], xs)

    c = Cell(0, ("p0", 0), "text 0")
    stop = Event()
    bad: list[str] = []
    writers = [Thread(target=write, args=(c, w, stop)) for w in (1, 2)]
    readers = [Thread(target=read, args=(c, bad)) for _ in range(2)]
    for t in writers + readers:
        t.start()
    for t in readers:
        t.join()
    stop.set()
    for t in writers:
        t.join()
    print("torn", bad)

    flag = [False]
    out: list[int] = []
    spinning = [Thread(target=spin, args=(flag, out)) for _ in range(2)]
    for t in spinning:
        t.start()
    print(churn(3000))
    flag[0] = True
    for t in spinning:
        t.join()
    print(out)
    counted()


if __name__ == "__main__":
    main()
