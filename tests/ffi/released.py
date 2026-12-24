"""snakehead.ffi: what was made from a cdata of ffi.from_buffer is refused once ffi.release() has given the
buffer back, whose bytes may move then (tests/ffi_test.py; CPython's cffi reads the memory still). And
a struct bound to a name makes no cdata, so @noalloc code may do it."""

from collections.abc import Callable
from typing import Annotated

from _tiny_structs import ffi
from snakehead.pragma import noalloc


@noalloc
def paint(ps: Annotated[ffi.CData, "tiny_rgb *"], n: int) -> None:
    for i in range(n):
        o = ps[i]
        o.r = i
        o.g = 7


def attempt(what: str, f: Callable[[], None]) -> None:
    try:
        f()
        print(what, "ok")
    except (RuntimeError, IndexError) as e:
        print(what, type(e).__name__, e)


def main() -> None:
    raw = bytearray(9)
    ps = ffi.from_buffer("tiny_rgb[]", raw)
    paint(ps, 3)
    print(raw)
    o = ps[1]
    kept = ps[2]
    p = ps + 1
    print(o.g, kept.r, p[0].g, kept)
    ffi.release(ps)
    raw.clear()
    try:
        print(o.g)
    except RuntimeError as e:
        print(e)
    try:
        o.r = 1
    except RuntimeError as e:
        print(e)

    def store() -> None:
        kept.r = 1

    attempt("kept", lambda: print(kept.r))
    attempt("kept =", store)
    attempt("p", lambda: print(p[0].g))
    attempt("p[1]", lambda: print(p[1]))
    attempt("ps", lambda: print(ps[0].g))
    print(raw)


if __name__ == "__main__":
    main()
