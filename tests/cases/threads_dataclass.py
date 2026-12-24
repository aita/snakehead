"""The methods a dataclass gets (==, order, repr) and nested lists compared, while other threads change
what is compared."""

from dataclasses import dataclass, field
from threading import Thread


@dataclass(order=True)
class P:
    x: int
    y: int
    tags: list[str] = field(default_factory=list, compare=False)


@dataclass
class Q:
    a: list[list[int]]
    b: dict[str, list[int]]
    p: P


def work(q: Q, r: Q, k: int, out: list[int]) -> None:
    n = 0
    for i in range(400):
        if k == 0:
            q.a[i % 3] = [i, i]
            q.b["k"] = [i]
            q.p = P(i, i, ["t"])
        elif k == 1:
            r.a[i % 3] = [i, i]
            r.b["k"] = [i]
            r.p.tags.append("u")
            r.p.tags.pop()
        elif k == 2:
            if q == r:
                n += 1
            if q.a == r.a:
                n += 1
            if r.a == q.a:
                n += 1
            if q.p < r.p or q.p >= r.p:
                n += 1
        else:
            if r == q:
                n += 1
            if r.b == q.b:
                n += 1
            if len(repr(q)) > 5:
                n += 1
            if q.a < r.a:
                n += 1
            c = [q.a, r.a]
            if c == [r.a, q.a]:
                n += 1
    out.append(1)


def main() -> None:
    q = Q([[1], [2], [3]], {"k": [1]}, P(1, 2))
    r = Q([[1], [2], [3]], {"k": [1]}, P(1, 2))
    out: list[int] = []
    ts = [Thread(target=work, args=(q, r, k, out)) for k in range(4)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(len(out), len(q.a), len(r.a), len(r.p.tags))


if __name__ == "__main__":
    main()
