"""snakehead.ffi: a call of C holds up no other thread. While one thread is in C, for as long as it takes, the
others work and collect; what C was given lives until it returns; what C calls runs beside them
(tests/ffi_test.py compares with CPython's cffi, which lets go of the GIL)."""

from threading import Lock, Thread
from typing import Any

from _tiny_waits import ffi, lib


class Node:
    def __init__(self, n: int) -> None:
        self.n = n
        self.next: Node | None = None


class Shared:
    def __init__(self) -> None:
        self.lock = Lock()
        self.head: Node | None = None
        self.steps = 0
        self.texts: list[str] = []


SHARED = Shared()


@ffi.def_extern()
def on_step(i: int, x: Any) -> int:
    texts = [str(i + k) for k in range(5)]
    with SHARED.lock:
        SHARED.steps += 1
        SHARED.texts = texts
    n: int = x[0]
    return len(texts) + n


def churn(rounds: int) -> None:
    """Makes what the threads share, and lets go of it: the shared heap is collected again and again."""
    for i in range(rounds):
        first = Node(0)
        for k in range(50):
            node = Node(k)
            node.next = first
            first = node
        with SHARED.lock:
            SHARED.head = first


def waits(others: int) -> None:
    lib.meet(others)


def count(k: int) -> int:
    n: int = lib.late_text(" ".join(["a" * (k % 7)] * 20).encode(), b"a", 2)
    return n


def late(out: list[int], at: int) -> None:
    total = 0
    for k in range(20):
        total += lib.late_sum(ffi.new("int[]", [k, k + 1, k + 2]), 3, 1)
        total += count(k)
        r = lib.late_struct(ffi.new("late *", [k, 2, 3]), 1)
        total += r.a * r.b * r.c
    out[at] = total


def calls(out: list[int], at: int, others: int) -> None:
    out[at] = sum([lib.each(20) for _ in range(30)]) + lib.each_then_meet(10, others)


def main() -> None:
    out = [0] * 4
    # (they are in C until this thread, which collects meanwhile, comes too)
    threads = [Thread(target=waits, args=(5,)) for _ in range(3)]
    threads.append(Thread(target=calls, args=(out, 2, 5)))
    threads += [Thread(target=late, args=(out, k)) for k in range(2)]
    for t in threads:
        t.start()
    churn(6000)
    lib.meet(5)
    churn(1000)
    for t in threads:
        t.join()
    print(out, SHARED.steps, len(SHARED.texts))
    head = SHARED.head
    n = 0
    while head is not None:
        n += 1
        head = head.next
    print(n)


main()
