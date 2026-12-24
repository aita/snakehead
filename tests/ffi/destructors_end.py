"""snakehead.ffi: the destructors (ffi.gc) of what a program still has at its end, the last made first, and one that
makes another (tests/ffi_test.py: the order is Snakehead's, and CPython's cffi calls no def_extern function
by then)."""

from _tiny_gc_calls import ffi, lib


@ffi.def_extern()
def on_close(id: int) -> None:
    print("closing", id, first.id)
    if id == 4:
        made.append(ffi.gc(lib.res_open(5), lib.res_close_calling))
    if id == 3:
        raise ValueError("three")


first = ffi.gc(lib.res_open(1), lib.res_close_calling)
gone = ffi.gc(lib.res_open(2), lib.res_close_calling)
made = [ffi.gc(lib.res_open(i), lib.res_close_calling) for i in (3, 4)]
taken = ffi.gc(lib.res_open(6), lib.res_close_calling)
ffi.gc(taken, None)
ffi.release(gone)


def pending() -> None:
    held = ffi.gc(lib.res_open(7), lib.res_close_calling)
    print("end", held.id)


pending()
