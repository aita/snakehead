"""snakehead.ffi: what was made from a cdata of ffi.from_buffer is refused once ffi.release() has given the
buffer back, whose bytes may move then (tests/ffi_test.py; CPython's cffi reads the memory still). And
a struct bound to a name makes no cdata, so @noalloc code may do it."""

from collections.abc import Callable
from typing import Annotated

from _tiny_structs import ffi, lib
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


def slices() -> None:
    """A slice and a buffer made before the release: each way to read and to write them."""
    raw = bytearray(b"0123456789" * 10)
    p = ffi.from_buffer(raw)
    q = ffi.from_buffer("unsigned char[]", raw)
    s, t, b = p[2:6], q[2:6], ffi.buffer(p, 8)
    print(ffi.string(s), list(t), b[:3], s[1])
    ffi.release(p)
    ffi.release(q)
    del raw[4:]
    raw.extend(b"x" * 100000)
    junk = [bytearray(b"J" * 100) for _ in range(100)]
    fresh = ffi.new("unsigned char[4]")

    def store() -> None:
        t[0] = 1

    def store_slice() -> None:
        t[0:2] = b"ab"

    def store_buffer() -> None:
        b[0:2] = b"ab"

    def store_byte() -> None:
        b[0] = b"a"

    def copied() -> None:
        fresh[0:4] = t

    attempt("s[i]", lambda: print(t[0]))
    attempt("s[i] =", store)
    attempt("list", lambda: print(list(t)))
    attempt("string", lambda: print(ffi.string(s)))
    attempt("buffer", lambda: print(ffi.buffer(s)[:]))
    attempt("s[a:b]", lambda: print(t[0:1]))
    attempt("s[a:b] =", store_slice)
    attempt("= s", copied)
    attempt("unpack", lambda: print(ffi.unpack(t, 2)))
    attempt("b[:]", lambda: print(b[:]))
    attempt("b[a:b]", lambda: print(b[1:3]))
    attempt("b[i]", lambda: print(b[0]))
    attempt("bytes(b)", lambda: print(bytes(b)))
    attempt("b[a:b] =", store_buffer)
    attempt("b[i] =", store_byte)
    attempt("memmove from", lambda: ffi.memmove(fresh, t, 4))
    attempt("memmove to", lambda: ffi.memmove(b, fresh, 4))
    attempt("past the end", lambda: print(t[4]))
    print(raw[:6], len(junk), list(fresh))


def arguments() -> None:
    """Given to a C function."""
    points, colours = bytearray(3 * ffi.sizeof("tiny_point")), bytearray(6)
    p, c = ffi.from_buffer("tiny_point *", points), ffi.from_buffer("tiny_rgb[]", colours)
    q, one = p + 1, c[1]
    print(lib.tiny_point_chain(q), lib.helper_mix(one, one, 0.5).r)
    ffi.release(p)
    ffi.release(c)
    attempt("p to C", lambda: print(lib.tiny_point_chain(p)))
    attempt("p + 1 to C", lambda: print(lib.tiny_point_chain(q)))
    attempt("c[1] to C", lambda: print(lib.helper_mix(one, one, 0.5)))


def main() -> None:
    slices()
    arguments()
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
