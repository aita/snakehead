"""snakehead.ffi: ffi.gc, a destructor of C, ended by ffi.release(), by a `with`, taken away, and called for what
the program lets go of (tests/ffi_test.py compares with CPython's cffi)."""

from typing import Annotated, TypeAlias

from _tiny_gc import ffi, lib

Res: TypeAlias = Annotated[ffi.CData, "res *"]


def log() -> list[int]:
    got = [lib.log_at(i) for i in range(lib.log_len())]
    lib.log_clear()
    return got


def attempt(what: str, p: Res) -> None:
    try:
        ffi.release(p)
        print(what, "released", log())
    except ValueError as e:
        print(what, e, log())
    try:
        ffi.gc(p, None)
        print(what, "none", log())
    except TypeError as e:
        print(what, e, log())
    try:
        with p:
            print(what, "in", p.id, log())
        print(what, "left", log())
    except ValueError as e:
        print(what, e, log())


class Resource:
    def __init__(self, n: int) -> None:
        self.p = ffi.gc(lib.res_open(n), lib.res_close)
        self.n = n


def by_hand() -> None:
    p = ffi.gc(lib.res_open(1), lib.res_close)
    print(p.id, log())
    ffi.release(p)
    ffi.release(p)
    print(p.id, log())
    q = ffi.gc(lib.res_open(2), lib.res_close)
    ffi.gc(q, None)
    ffi.gc(q, None)
    ffi.release(q)
    print("taken away", log())
    plain = lib.res_open(3)
    attempt("plain", plain)
    owned = ffi.gc(plain, lib.res_close)
    print(owned == plain, ffi.sizeof(owned) == ffi.sizeof("res *"))
    attempt("derived", owned + 0)
    attempt("cast", ffi.cast("res *", owned))
    attempt("owned", owned)


def with_blocks() -> None:
    with ffi.gc(lib.res_open(10), lib.res_close) as r:
        print("in", r.id, log())
    print("after", r.id, log())
    with r:
        pass
    print("again", log())
    try:
        with ffi.gc(lib.res_open(11), lib.res_close) as a, ffi.gc(lib.res_open(12), lib.res_close_int) as b:
            print(a.id + b.id)
            raise ValueError("left")
    except ValueError as e:
        print(e, log())
    for i in range(3):
        with ffi.gc(lib.res_open(20 + i), lib.res_close):
            if i == 0:
                continue
            if i == 1:
                break
    print("loop", log())
    with ffi.new("res *", [13]) as n:
        print(n.id)
    print("new", log())


def kinds() -> None:
    p = ffi.gc(lib.res_open(30), lib.res_close_int, 100)
    q = ffi.gc(lib.res_open(31), lib.res_close_pointer, size=0)
    r = ffi.gc(cdata=lib.res_open(32), destructor=lib.any_close, size=-5)
    xs = ffi.new("int[3]", [7, 8, 9])
    ys = ffi.gc(xs, lib.ints_close)
    print(len(ys), ys[2], ys == xs)
    n = ffi.gc(ffi.cast("res *", 0), lib.res_close)
    v = ffi.gc(ffi.NULL, lib.any_close)
    for c in (p, q, r, n):
        ffi.release(c)
    ffi.release(ys)
    ffi.release(v)
    print("kinds", log())
    inner = ffi.gc(lib.res_open(33), lib.res_close)
    nested = ffi.gc(inner, lib.any_close)
    ffi.release(nested)
    print("nested", log())
    ffi.release(inner)
    print("nested", log())


def lent() -> None:
    data = bytearray(b"abcd")
    b = ffi.from_buffer("char[]", data)
    g = ffi.gc(ffi.cast("char *", b), lib.any_close)
    print(g[1], bytes(ffi.buffer(g, 4)))
    g[1] = b"x"
    ffi.release(g)
    print(data, log())


def make_new(n: int) -> int:
    # the memory is ffi.new's: it lives until the destructor returned
    p = ffi.gc(ffi.new("res *", [n]), lib.res_fini)
    id: int = p.id
    return id


def make_opened(n: int) -> int:
    id: int = Resource(n).p.id
    return id


def made() -> int:
    """A hundred, all dropped; what their ids come to. (In a function of its own, whose frame is gone when dropped() waits.)"""
    want = 0
    for i in range(1, 51):
        want += make_new(i) + make_opened(100 + i)
    return want


def deep(n: int, a: int, b: int, c: int) -> int:
    """Calls that write over what earlier ones left on the stack."""
    if n == 0:
        return a + b + c
    words = [n, a, b, c]
    return deep(n - 1, c, a, b) + len(words)


def dropped() -> None:
    log()
    want = made()
    spare: list[list[int]] = []
    rounds = 0
    # CPython's went at once; a collection finds them after a while (the mini collector's reads the stack as it is, so an old
    # word of a call above, left there, would keep what it names: deep() reaches as far, each time with frames that lie otherwise)
    while lib.log_len() < 100 and rounds < 200000:
        deep(20 + rounds % 7, rounds, 1, 2)
        spare = [[k] for k in range(100)]
        rounds += 1
    print("dropped", lib.log_len(), lib.log_sum() == want, len(spare) % 100)
    lib.log_clear()


by_hand()
with_blocks()
kinds()
log()
lent()
dropped()
print("end")
