# SPDX-License-Identifier: MIT
"""Threads that change what they share under locks alone, while the collector marks it: also built with --threads=racy,
where a container's own lock is there for the collector's sake and only while it marks. Each kind of container and of
field, each kind of change; what was taken out is looked at again after others were made."""

from collections.abc import Callable
from threading import Lock, Thread

BIG: int = 1 << 70


class Node:
    def __init__(self, n: int) -> None:
        self.n = n
        self.next: Node | None = None

    def whole(self) -> int:
        follow = self.next
        return self.n + (follow.n if follow is not None else 0)


def pair(n: int) -> Node:
    a = Node(n)
    a.next = Node(-n)
    return a


class Key:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Key) and self.n == other.n

    def __hash__(self) -> int:
        return self.n * 7


class Store:
    def __init__(self, k: int) -> None:
        self.lock = Lock()
        self.items: list[Node] = [pair(i) for i in range(120)]
        self.names: dict[str, Node] = {}
        self.keys: dict[Key, Node] = {}
        self.few: set[str] = set()
        self.wide: set[Key] = set()
        self.bytes = bytearray(16)
        self.pairs: list[tuple[int, Node]] = []
        self.last = pair(k)
        self.either: Node | str | None = None
        self.both: tuple[Node, str] = (pair(1), "one")
        self.count = BIG
        self.call: Callable[[], int] = lambda: 0


STORES = [Store(k) for k in range(3)]


def churn(n: int) -> int:
    total = 0
    for i in range(n):
        total += pair(i).whole()
    return total


def counter(start: int) -> Callable[[], int]:
    big = BIG + start
    node = pair(start)

    def step() -> int:
        nonlocal big, node
        big += 1
        old = node
        node = pair(old.n + 1)
        return big - BIG + old.whole()

    return step


def change(s: Store, i: int, k: int) -> int:
    """One change of each kind; what goes out is kept and looked at after."""
    n = i * 3 + k
    out: list[Node] = []
    items = s.items
    out.append(items[n % len(items)])
    items[n % len(items)] = pair(n)
    items.append(pair(n + 1))
    out.append(items.pop())
    out.append(items.pop(n % 7))
    items.insert(n % 11, pair(n + 2))
    if i % 9 == 0:
        out += items[5:25]
        items[5:25] = [pair(j) for j in range(20)]
        items.reverse()
    if i % 23 == 0:
        out.extend(items)
        kept = items[:]
        items.clear()
        items.extend(kept)
    name = str(n % 40)
    old = s.names.get(name)
    if old is not None:
        out.append(old)
    s.names[name] = pair(n)
    if i % 3 == 0:
        gone = s.names.pop(str((n + 5) % 40), None)
        if gone is not None:
            out.append(gone)
    s.keys[Key(n % 30)] = pair(n)
    if Key((n + 3) % 30) in s.keys:
        out.append(s.keys.pop(Key((n + 3) % 30)))
    s.few.add("x" + name)
    s.few.discard("x" + str((n + 11) % 40))
    s.wide.add(Key(n % 50))
    s.wide.discard(Key((n + 9) % 50))
    s.bytes[n % 16] = n % 256
    s.pairs.append((n, pair(n)))
    if len(s.pairs) > 40:
        out += [p[1] for p in s.pairs[:30]]
        del s.pairs[:30]
    out.append(s.last)
    s.last = pair(n)
    was = s.either
    s.either = pair(n) if i % 2 == 0 else "text" + name
    if isinstance(was, Node):
        out.append(was)
    out.append(s.both[0])
    s.both = (pair(n), "both" + name)
    number = s.count
    s.count = number + (1 << 65)
    s.count -= 1 << 65
    if i % 17 == 0:
        s.call = counter(n)
    total = s.call()
    churn(6)
    for x in out:
        if x.whole() != 0:
            return -1
    return 0 if number == BIG and total >= 0 else -1


def work(k: int, bad: list[int]) -> None:
    for i in range(160):
        s = STORES[(i + k) % len(STORES)]
        with s.lock:
            r = change(s, i, k)
        if r != 0:
            bad.append(i)
        churn(4)


def main() -> None:
    bads: list[list[int]] = [[] for _ in range(3)]
    ts = [Thread(target=work, args=(k, bads[k])) for k in range(3)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(bads)
    for s in STORES:
        print(
            len(s.items),
            all([x.whole() == 0 for x in s.items]),
            all([x.whole() == 0 for x in s.names.values()]),
            s.count == BIG,
        )


main()
