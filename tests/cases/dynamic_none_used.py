# SPDX-License-Identifier: MIT
# snakehead: dynamic
# A name that held no None where it was used is known to hold none after it, until it may be given another value: loops, handlers, branches and
# functions inside that change it.
from __future__ import annotations

from contextlib import suppress


class P:
    def __init__(self, n: int, next: P | None = None) -> None:
        self.n = n
        self.next = next

    def more(self) -> int:
        return self.n + 1


def pick(i: int) -> P | None:
    return P(i) if i > 0 else None


def handled(p: P) -> None:
    try:
        print(p.n)
        print(p.more(), p is None)
    except AttributeError as e:
        print(e, p is None)
    print(p is None)
    try:
        print(p.n)
    finally:
        print("finally", p is None)


def swallowed(p: P) -> None:
    with suppress(AttributeError):
        print(p.n)
    print("after", p is None, p == None)  # noqa: E711


def walked(p: P) -> int:
    total = 0
    for _ in range(4):
        if p is None:
            print("none in the loop")
            break
        total += p.n
        p = p.next
    print(p is None)
    return total


def until(p: P) -> int:
    k = 0
    while k < 5:
        k += p.n
        print(p is None)
        p = p.next
    return k


def branched(p: P, flag: bool) -> None:
    if flag:
        print(p.n)
    print(p is None)
    q: P = pick(0)
    ok = flag and p.n > 0
    print(ok, p is None, q is None)


def changed(p: P) -> None:
    def drop() -> None:
        nonlocal p
        p = pick(0)

    print(p.n)
    drop()
    print(p is None)


def named(p: P) -> None:
    print(p.__class__.__name__)
    print(p is None)


def tried(f) -> None:
    try:
        f()
    except AttributeError as e:
        print("AttributeError", e)


chain = P(1, P(2, None))
for i in (0, 3):
    tried(lambda: handled(pick(i)))
    swallowed(pick(i))
    branched(pick(i), i > 0)
    branched(pick(i), False)
    tried(lambda: changed(pick(i)))
    named(pick(i))
print(walked(chain), walked(pick(0)))
tried(lambda: until(chain))
