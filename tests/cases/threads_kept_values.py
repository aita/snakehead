# SPDX-License-Identifier: MIT
"""A field read again right after it was read or stored (the compiler keeps the value), and where it may not be kept:
a flag that a loop polls, a store through another name for the same object, a call that stores, a lock taken or
an object that another thread published in between."""

from threading import Event, Lock, Thread


class Node:
    def __init__(self, n: int, x: float) -> None:
        self.n = n
        self.x = x
        self.next: Node | None = None
        self.on = False


class Shared:
    def __init__(self) -> None:
        self.done = False
        self.ready = False
        self.count = 0
        self.total = 0.0
        self.last = Node(0, 0.0)
        self.box: Node | None = None
        self.lock = Lock()
        self.seen = Event()


ALL = Shared()
BIG = 1 << 62


def two_names(a: Node, b: Node) -> int:
    a.n = 1
    b.n = 2
    c = a.n
    a.n += 1
    b.x = 0.5
    a.x = 1.5
    if b.x > 1.0 and a.x > 1.0:
        c += 10
    return c * 100 + a.n * 10 + b.n


def set_n(a: Node, n: int) -> int:
    a.n = n
    return n


def through_calls(a: Node) -> int:
    a.n = 5
    total = a.n
    total += set_n(a, 7) + a.n
    total += a.n
    a.n = 9
    set_n(a, 11)
    return total * 100 + a.n


def big(a: Node) -> bool:
    a.n = BIG - 1
    a.x = 2.0
    a.n += 1
    a.n *= 4
    if a.n > BIG and a.x == 2.0:
        a.n -= 1
    return a.n == (1 << 64) - 1 and a.n // 2 == (1 << 63) - 1


def chain(a: Node) -> int:
    a.next = a
    b = Node(3, 0.0)
    if a.next is not None:
        a.next.next = b
    c = a.next
    assert c is not None
    return c.n


def branches(a: Node, k: int) -> int:
    a.n = k
    if k > 2:
        a.n = a.n + 1
    elif k == 1:
        a = Node(50, 0.0)
    out = a.n
    for _ in range(3):
        out = out * 2 + a.n
        a.n = out % 7
        out += a.n
    return out + a.n


def poll(s: Shared) -> int:
    turns = 0
    s.done = s.done or False
    while not s.done:
        turns += 1
    return 1 if turns >= 0 else 0


def poll_counted(s: Shared) -> bool:
    s.ready = False
    s.seen.set()
    for _ in range(10**12):
        if s.ready:
            return True
    return False


def published(s: Shared) -> bool:
    """What the other thread stored before it published an object is seen by who finds the object."""
    good = True
    for _ in range(300):
        s.count = 0
        s.box = None
        got = 0
        while got == 0:
            box = s.box
            if box is not None:
                got = box.n
        if s.count != got:
            good = False
    return good


def answer(s: Shared) -> None:
    s.seen.wait()
    for _ in range(200):
        s.ready = False
    s.ready = True


def publish(s: Shared) -> None:
    for i in range(1, 301):
        while s.box is not None:
            pass
        s.count = i
        s.box = Node(i, 0.0)


def add(s: Shared, n: int) -> None:
    for i in range(n):
        with s.lock:
            s.count += 1
            s.total += 0.5
            s.last = Node(s.count, s.total)
            assert s.last.n == s.count and s.last.x == s.total


def finish(s: Shared) -> None:
    s.done = True


def main() -> None:
    a = Node(0, 0.0)
    print(
        two_names(a, a), two_names(a, Node(4, 0.0)), through_calls(a), big(a), chain(a)
    )
    print([branches(Node(0, 0.0), k) for k in range(5)])
    s = ALL
    t = Thread(target=finish, args=(s,))
    t.start()
    print(poll(s))
    t.join()
    t = Thread(target=answer, args=(s,))
    t.start()
    print(poll_counted(s))
    t.join()
    s.box = Node(0, 0.0)
    t = Thread(target=publish, args=(s,))
    t.start()
    print(published(s))
    t.join()
    s.count = 0
    ts = [Thread(target=add, args=(s, 2000)) for _ in range(3)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(s.count, s.total, s.last.n == s.count)


main()
