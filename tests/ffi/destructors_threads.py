"""snakehead.ffi: ffi.gc in several threads: what each drops, one that all release at once, and one that
outlives the thread that made it (tests/ffi_test.py compares with CPython's cffi)."""

from threading import Thread
from typing import Annotated, TypeAlias

from _tiny_gc import ffi, lib

Res: TypeAlias = Annotated[ffi.CData, "res *"]


class Box:
    def __init__(self) -> None:
        self.items: list[Res] = []
        self.spare: list[int] = []


BOX = Box()
SHARED = ffi.gc(lib.res_open(100000), lib.res_close)


def use(n: int) -> int:
    p = ffi.gc(ffi.new("res *", [n]), lib.res_fini)
    q = ffi.cast("res *", p)
    id: int = q.id
    return id


def work(k: int, out: list[int]) -> None:
    total = 0
    for i in range(500):
        total += use(1)
        with ffi.gc(lib.res_open(1), lib.res_close) as r:
            total += r.id
    ffi.release(SHARED)
    BOX.items.append(ffi.gc(ffi.new("res *", [10000]), lib.res_fini))
    out[k] = total


def main() -> None:
    out = [0] * 4
    threads = [Thread(target=work, args=(k, out)) for k in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    # (a thread that ends calls the destructors of what it dropped)
    print(out, lib.log_len(), lib.log_sum())
    print(sum([ffi.cast("res *", p).id for p in BOX.items]))
    ffi.release(BOX.items.pop())
    print(lib.log_len())
    BOX.items.clear()
    rounds = 0
    # (what the threads share is collected as what they share is made)
    while lib.log_len() < 4005 and rounds < 400000:
        BOX.spare = [k for k in range(100)]
        rounds += 1
    print(lib.log_len(), lib.log_sum())


main()
