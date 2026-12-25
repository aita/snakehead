"""snakehead.ffi, ffi.dlopen in several threads: one library whose functions they look up at once, and
one that each opens and closes (tests/ffi_test.py)."""
import os
import threading
from typing import Annotated, Any, TypeAlias

from _tiny_dl import ffi

Tiny: TypeAlias = Annotated[Any, ffi.dlopen]

PATH = os.environ["TINY_LIBRARY"]
THREADS = 6
ROUNDS = 40


class Shared:
    def __init__(self) -> None:
        self.lib = ffi.dlopen(PATH)
        self.lock = threading.Lock()
        self.total = 0
        self.refused = 0


def work(shared: Shared, k: int) -> None:
    total = 0
    refused = 0
    for i in range(ROUNDS):
        lib = shared.lib
        total += lib.tiny_add_i32(i, k) + lib.tiny_point_sum(lib.tiny_point_make(i, 1))
        box = ffi.gc(lib.tiny_box_new(i), lib.tiny_box_free)
        total += lib.tiny_box_get(box)
        own = ffi.dlopen(PATH)
        add = own.tiny_add_i64
        total += add(i, 1)
        ffi.dlclose(own)
        try:
            own.tiny_add_i64(1, 2)
        except ffi.error:
            refused += 1
        if i % 8 == k:
            with shared.lock:
                shared.lib = ffi.dlopen(PATH)
    with shared.lock:
        shared.total += total
        shared.refused += refused


def main() -> None:
    shared = Shared()
    threads = [threading.Thread(target=work, args=(shared, k)) for k in range(THREADS)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    print(shared.total, shared.refused)


if __name__ == "__main__":
    main()
