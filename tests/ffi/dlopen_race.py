"""snakehead.ffi: functions of a library that ffi.dlopen opened looked up in some threads while another closes it, its
only opening (tests/ffi_test.py): each read gives the function or raises ffi.error."""
import os
import shutil
import tempfile
import threading
from typing import Annotated, Any, TypeAlias

from _tiny_dl import ffi

Tiny: TypeAlias = Annotated[Any, ffi.dlopen]

ROUNDS = 1500


class Shared:
    def __init__(self, path: str) -> None:
        self.lib = ffi.dlopen(path)
        self.done = False
        self.odd = 0


def read(shared: Shared) -> None:
    while not shared.done:
        lib = shared.lib
        try:
            lib.tiny_add_i8
            lib.tiny_add_u8
            lib.tiny_add_i32
            lib.tiny_add_i64
            lib.tiny_mul_u64
            lib.tiny_u64_max
            lib.tiny_uint
            lib.tiny_schar
            lib.tiny_half
            lib.tiny_mix
            lib.tiny_not
            lib.tiny_store
            lib.tiny_load
            lib.tiny_flip
            lib.tiny_upper
            lib.tiny_sum
            lib.tiny_greeting
            lib.tiny_find
        except ffi.error as e:
            if "has been closed" not in str(e):
                shared.odd += 1


def main() -> None:
    # (a file of its own: nothing else of the process keeps it loaded)
    d = tempfile.mkdtemp()
    path = os.path.join(d, "only_" + os.path.basename(os.environ["TINY_LIBRARY"]))
    shutil.copyfile(os.environ["TINY_LIBRARY"], path)
    shared = Shared(path)
    threads = [threading.Thread(target=read, args=(shared,)) for _ in range(3)]
    for t in threads:
        t.start()
    for _ in range(ROUNDS):
        ffi.dlclose(shared.lib)
        shared.lib = ffi.dlopen(path)
    shared.done = True
    for t in threads:
        t.join()
    print(shared.odd, shared.lib.tiny_add_i32(1, 2))
    ffi.dlclose(shared.lib)
    shutil.rmtree(d, ignore_errors=True)


if __name__ == "__main__":
    main()
