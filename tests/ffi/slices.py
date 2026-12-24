"""snakehead.ffi: slices of a pointer or an array, read and assigned, ffi.unpack, and ffi.from_buffer of a
bytes (tests/ffi_test.py compares with CPython's cffi)."""

from collections.abc import Callable

from _tiny_pointers import ffi, lib


def attempt(what: str, f: Callable[[], None]) -> None:
    try:
        f()
        print(what, "ok")
    except (ValueError, IndexError, OverflowError, RuntimeError) as e:
        print(what, type(e).__name__, e)


def read() -> None:
    a = ffi.new("int[5]", [1, 2, 3, 4, 5])
    s = a[1:4]
    print(s, len(s), list(s), s[2], ffi.sizeof(s), s == a + 1)
    print(s[1:2], s[1:2][0], a[2:2], ffi.buffer(a[1:2])[:])
    s[0] = 20
    print(list(a), sum([x for x in a[0:3]]))
    q = ffi.cast("int *", a + 2)
    print(q[-1:2], list(q[-1:2]))
    fixed = ffi.new("int32_t[]", [1, 2, 3])
    lib.tiny_fill(fixed[1:3], 2, 7)
    print(list(fixed), lib.tiny_sum(fixed[0:2], 2))
    text = ffi.new("char[]", b"hello")
    print(ffi.string(text[1:3]), text[0:5])
    null = ffi.cast("int *", 0)
    print(null[0:1], len(null[0:0]))
    big = 2**70
    attempt("past", lambda: print(a[0:6]))
    attempt("backwards", lambda: print(a[3:1]))
    attempt("negative", lambda: print(a[-1:2]))
    attempt("item", lambda: print(a[1:3][2]))
    attempt("huge", lambda: print(a[0:big]))
    attempt("release", lambda: ffi.release(a[1:3]))


def assign() -> None:
    a = ffi.new("int[5]", [1, 2, 3, 4, 5])
    c = ffi.new("char[6]", b"hello")
    u = ffi.new("unsigned char[4]")
    i = ffi.new("signed char[3]")
    xs = [8, 9]

    def store(lo: int, hi: int, v: list[int]) -> None:
        a[lo:hi] = v

    def chars(v: bytes) -> None:
        c[0:2] = v

    def octets(v: bytes) -> None:
        u[0:2] = v

    def small(v: bytes) -> None:
        i[0:2] = v

    def copied(lo: int, hi: int) -> None:
        a[0:2] = a[lo:hi]

    a[1:3] = xs
    a[3:5] = (6, 7)
    print(list(a))
    a[0:3] = a[1:4]
    print(list(a))
    for lo, hi, v in [(1, 3, [5]), (1, 3, [4, 5, 6]), (0, 9, [1]), (2, 2, [1]), (0, 2, [7, 2**40])]:
        attempt(f"a[{lo}:{hi}]", lambda: store(lo, hi, v))
        print(list(a))
    attempt("two", lambda: copied(3, 5))
    attempt("three", lambda: copied(2, 5))
    c[0:2] = b"xy"
    c[2:4] = bytearray(b"zw")
    c[4:5] = [b"!"]
    print(ffi.string(c))
    attempt("three chars", lambda: chars(b"abc"))
    u[1:3] = b"\xfea"
    attempt("three octets", lambda: octets(b"abc"))
    attempt("one octet", lambda: octets(b"z"))
    print(list(u))
    attempt("small", lambda: small(b"a\xff"))
    print(list(i))


def unpacked() -> None:
    a = ffi.new("int[5]", [1, 2, 3, 4, 5])
    print(ffi.unpack(a, 3), ffi.unpack(a + 3, 2), ffi.unpack(a, 0))
    print(ffi.unpack(ffi.new("char[]", b"a\0b"), 3), ffi.unpack(ffi.new("unsigned char[]", b"ab"), 2))
    print(ffi.unpack(ffi.new("double[2]", [0.5, 1.5]), length=2), ffi.unpack(ffi.new("int **"), 1))
    attempt("null", lambda: print(ffi.unpack(ffi.cast("int *", 0), 1)))
    attempt("negative", lambda: print(ffi.unpack(a, -1)))


def constant() -> None:
    data = b"abc" * 5
    p = ffi.from_buffer(data)
    print(p, len(p), p[1], bytes(ffi.buffer(p)) == data, ffi.string(p[1:4]))
    w = ffi.from_buffer("unsigned char[]", data)
    print(w, lib.tiny_checksum(w, 15) == lib.tiny_checksum(data, 15), w[3:6])
    print(ffi.from_buffer("int[]", data), ffi.from_buffer("char *", data), ffi.from_buffer(b""))
    attempt("too small", lambda: print(ffi.from_buffer("char[16]", data)))
    ffi.release(p)
    print(p, w[0])
    kept = [ffi.from_buffer("unsigned char[]", bytes([k] * 100)) for k in range(50)]
    print(sum([q[99] for q in kept]))


def main() -> None:
    read()
    assign()
    unpacked()
    constant()


main()
