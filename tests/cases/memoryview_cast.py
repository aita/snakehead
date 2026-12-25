# mypy: disable-error-code="call-overload, comparison-overlap"
"""memoryview.cast(): a view's bytes as ints of a size, and back."""
from collections.abc import Callable


def error(what: str, f: Callable[[], object]) -> None:
    try:
        f()
        print(what, "raised nothing")
    except (TypeError, ValueError, IndexError) as e:
        print(what, type(e).__name__, e)


def store(v: memoryview, i: int, x: int) -> int:
    v[i] = x
    return 0


def put(v: memoryview, x: bytes | memoryview) -> int:
    v[:1] = x
    return 0


def kinds(v: memoryview) -> None:
    for code in ("B", "b", "H", "h", "I", "i", "Q", "q", "@I"):
        c = v.cast(code)
        print(code, c.format, c.itemsize, len(c), c.nbytes, c.shape, c.strides, c.tolist(), c[0], c[-1], list(c) == c.tolist())
        print(list(reversed(c)) == c.tolist()[::-1], c.tobytes() == v.tobytes(), c.hex() == v.hex(), sum(c), c.cast("B") == v)
        for i in (len(c), -len(c) - 1, 2**62, 2**63, -(2**70)):
            error("item", lambda: c[i])
    for code in ("l", "L", "n", "N"):
        c = v.cast(code)
        print(code, c.itemsize * len(c), c.cast("B") == v)


def parts(v: memoryview) -> None:
    c = v.cast("I")
    print(c[1:3].tolist(), c[1:3].tobytes(), c[-1:].tolist(), c[2:1].tolist(), c[1:][1:].tolist(), c[1:3].cast("B").tolist())
    print(v[1:5].cast("I")[0], v[1:1].cast("I").tolist(), v[3:9].cast("H").tolist(), v.cast("b").cast("H")[0])
    print(memoryview(c).format, memoryview(c)[1] == c[1], c.toreadonly().format, c.readonly, c.contiguous)
    print(c.index(c[1]), c.count(c[1]), c[2] in c, -1 in c, c[1:].index(c[2]), c.index(c[2], -3, -1))
    error("index", lambda: c.index(-5))
    error("index past", lambda: c.index(c[1], 2))


def errors(v: memoryview) -> None:
    c = v.cast("I")
    error("two", lambda: c.cast("H"))
    error("same", lambda: c.cast("I"))
    error("length", lambda: v[1:].cast("I"))
    for code in ("x", "<I", "II", "", "z", "@", "@@I", "I@"):
        error(repr(code), lambda: v.cast(code))


def stores(a: bytearray) -> None:
    v = memoryview(a)
    for code, bits, signed in (("b", 8, True), ("H", 16, False), ("h", 16, True), ("I", 32, False), ("i", 32, True), ("Q", 64, False), ("q", 64, True)):
        c = v.cast(code)
        low, high = (-(1 << bits - 1), (1 << bits - 1) - 1) if signed else (0, (1 << bits) - 1)
        c[0] = low
        c[-1] = high
        c[1] = 77
        print(code, c[0], c[-1], c[1], a.hex())
        error("low", lambda: store(c, 0, low - 1))
        error("high", lambda: store(c, 0, high + 1))
        error("high, outside", lambda: store(c, len(c), high + 1))
        error("outside", lambda: store(c, len(c), 0))
    c = v.cast("I")
    c[:1] = memoryview(b"abcd").cast("I")
    print(a[:8])
    c[1:3] = c[0:2]
    print(a[:16])
    error("a bytes", lambda: put(c, b"abcd"))
    error("another format", lambda: put(c, memoryview(b"abcd").cast("i")))
    error("bytes", lambda: put(c, memoryview(b"abcd")))
    error("too long", lambda: put(c, memoryview(b"abcdefgh").cast("I")))
    ro = memoryview(b"abcd").cast("H")
    error("read only", lambda: store(ro, 0, 1))
    c.release()
    error("released", lambda: c[0])
    error("released", lambda: c.cast("B"))
    print(v[0])


def equal() -> None:
    a = bytearray(range(250, 256)) + bytearray(10)
    i = memoryview(a).cast("I")
    one = memoryview(b"\x01\0\0\0").cast("I")
    print(i == i, i == a, a == i, i == memoryview(a).cast("i"), memoryview(a).cast("b") == memoryview(a), i == memoryview(bytes(a)).cast("I"))
    print(one == memoryview(b"\x01"), one == b"\x01", one == b"\x01\0\0\0", one != b"\x01")
    print(hash(memoryview(b"ab").cast("b")) == hash(b"ab"))
    error("hash", lambda: hash(one))
    print(bytes(i) == a, bytearray(i) == a, a.find(i[1:2]), int.from_bytes(i[1:2], "little") == i[1])


def main() -> None:
    a = bytearray(range(1, 17))
    kinds(memoryview(a))
    kinds(memoryview(bytes(range(240, 256))))
    parts(memoryview(a))
    errors(memoryview(a))
    stores(a)
    equal()


main()
