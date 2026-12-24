"""snakehead.ffi: handles made, given to C and dropped by several threads at once, one of them used by all
(tests/ffi_test.py compares with CPython's cffi)."""

from threading import Lock, Thread
from typing import Any

from _tiny_callbacks import ffi, lib


class Sum:
    def __init__(self) -> None:
        self.lock = Lock()
        self.value = 0


@ffi.def_extern()
def on_visit(value: int, data: Any) -> int:
    state: object = ffi.from_handle(data)
    if isinstance(state, Sum):
        with state.lock:
            state.value += value
    return 0


SHARED = Sum()
HANDLE = ffi.new_handle(SHARED)


def work(k: int, out: list[int]) -> None:
    total = 0
    for i in range(300):
        own = Sum()
        h = ffi.new_handle(own)
        lib.tiny_each(4, lib.on_visit, h)
        lib.tiny_each(3, lib.on_visit, HANDLE)
        total += own.value
    out[k] = total


def main() -> None:
    out = [0] * 4
    threads = [Thread(target=work, args=(k, out)) for k in range(4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    print(out, SHARED.value)


main()
