"""Collections while C++ of the VM is at work: beneath a sort's key, a comparison of lists, a dict's __eq__ and __hash__, a
generator's step and the `finally` of a dropped one, with the values held by nothing but what waits (typed code)."""
from typing import Any, Iterator, Optional


class Big:
    """A field of each kind that a collector must tell apart."""

    def __init__(self, n: int) -> None:
        self.n = n
        self.big = 10**25 + n
        self.maybe: Optional[int] = 10**22 + n if n % 2 else None
        self.names: dict[str, int] = {"n" + str(n): 10**21 + n}
        self.numbers: dict[int, str] = {n: "number " + str(n)}
        self.many: list[int] = [10**20 + n, n]
        self.any: Any = 10**30 + n


def churn(n: int) -> int:
    """Makes garbage, with a loop's safe points."""
    t = 0
    for i in range(n):
        t += len(str(i) + "x") + len([i, i])
    return t


class Key:
    def __init__(self, k: int) -> None:
        self.k = k
        self.text = "key " + str(k)

    def __eq__(self, other: object) -> bool:
        churn(6)
        return isinstance(other, Key) and other.k == self.k

    def __hash__(self) -> int:
        churn(4)
        return self.k % 5

    def __lt__(self, other: "Key") -> bool:
        churn(3)
        return self.k < other.k


def by_text(b: Big) -> str:
    churn(5)
    return str(b.big) + "/" + str(b.maybe)


def steps(n: int, log: list[str]) -> Iterator[str]:
    kept = ["kept " + str(n)]
    try:
        for i in range(n):
            kept.append("step " + str(i))
            yield kept[-1]
    finally:
        churn(8)
        log.append(kept[0] + ", " + str(len(kept)))


def first(n: int, log: list[str]) -> str:
    for s in steps(n, log):
        return s + "!"
    return ""


def turn_ints(rows: list[Big], carried: int) -> int:
    """Big ints move from one field, item or dict to the next: each held by one place."""
    maybe: Optional[int] = 10**22
    for r in rows:
        r.big, carried = carried, r.big
        r.many[0], carried = carried, r.many[0]
        key = "n" + str(r.n)
        r.names[key], carried = carried, r.names[key]
        r.maybe, maybe = maybe, r.maybe
    return carried


def turn_strs(rows: list[Big], carried: str) -> str:
    for r in rows:
        r.numbers[r.n], carried = carried, r.numbers[r.n]
    return carried


def main() -> None:
    rows = [Big(i) for i in range(40)]
    carried, text = 10**25 + 1000, "number -1"
    for _ in range(90):
        carried = turn_ints(rows, carried)
        text = turn_strs(rows, text)
    print(sum(r.big + r.many[0] + r.names["n" + str(r.n)] for r in rows) + carried)
    print(sorted(r.numbers[r.n] for r in rows)[:3], text, sum(1 for r in rows if r.maybe is None))
    print([r.n for r in sorted([Big(i * 7 % 30) for i in range(30)], key=by_text)][:6])
    print(max([Big(i) for i in range(12)], key=by_text).n, min([Big(i) for i in range(12)], key=by_text).n)

    d: dict[Key, str] = {}
    for i in range(60):
        d[Key(i * 11 % 31)] = "value " + str(i)
    print(len(d), d[Key(3)], Key(40) in d, d.pop(Key(4)), [k.text for k in d][:4])
    print([Key(1), Key(2)] == [Key(1), Key(2)], [Key(i) for i in range(9)].index(Key(7)), Key(3) in [Key(i) for i in range(9)])
    print([k.text for k in sorted([Key(i * 5 % 13) for i in range(13)])][:3])

    log: list[str] = []
    got = [first(n, log) for n in range(1, 25)]
    churn(300)
    print(got[-1], len(log), log[0], log[-1])


main()
