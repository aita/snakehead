"""ffi.from_buffer: a bytearray's own bytes as a C array, and ffi.new of a list of a fixed width
(tests/ffi_test.py compares with CPython's cffi)."""

from array import array
from collections.abc import Callable

from _tiny_pointers import ffi, lib
from snakehead.types import f32, i16, u8, u16, u32, u64


def attempt(what: str, f: Callable[[], None]) -> None:
    try:
        f()
        print(what, "ok")
    except (BufferError, ValueError, IndexError, OverflowError) as e:
        print(what, type(e).__name__, e)


def resized(raw: bytearray) -> None:
    def clear() -> None:
        raw.clear()

    def pop() -> None:
        raw.pop()

    def pop_at() -> None:
        raw.pop(99)

    def item() -> None:
        del raw[0]

    def part() -> None:
        del raw[0:2]

    def nothing() -> None:
        del raw[0:0]

    def steps() -> None:
        del raw[0:4:2]

    def longer() -> None:
        raw[0:2] = b"abc"

    def same() -> None:
        raw[0:2] = b"ab"

    def add() -> None:
        nonlocal raw
        raw += b"z"

    def times() -> None:
        nonlocal raw
        raw *= 2

    def once() -> None:
        nonlocal raw
        raw *= 1

    attempt("append", lambda: raw.append(1))
    attempt("append 300", lambda: raw.append(300))
    attempt("extend", lambda: raw.extend(b"a"))
    attempt("extend by none", lambda: raw.extend(b""))
    attempt("insert", lambda: raw.insert(0, 1))
    attempt("remove", lambda: raw.remove(0))
    attempt("remove 9", lambda: raw.remove(9))
    attempt("reverse", lambda: raw.reverse())
    for f, name in [
        (clear, "clear"),
        (pop, "pop"),
        (pop_at, "pop_at"),
        (item, "item"),
        (part, "part"),
        (nothing, "nothing"),
        (steps, "steps"),
        (longer, "longer"),
        (same, "same"),
        (add, "add"),
        (times, "times"),
        (once, "once"),
    ]:
        attempt(name, f)


def words(raw: bytearray) -> int:
    p = ffi.from_buffer("uint32_t[]", raw)
    total = 0
    for i in range(len(p)):
        total += p[i]
        p[i] = i + 1
    ffi.release(p)
    return total


def arrays() -> None:
    """An array.array's own bytes, as a bytearray's."""
    a = array("I", [1, 2, 3])
    p = ffi.from_buffer("uint32_t[]", a)
    print(p, len(p), list(p))
    p[1] = 20
    a[2] = 30
    print(a.tolist(), p[2])
    raw = ffi.from_buffer("uint8_t[]", a)
    print(len(raw), raw[4])
    attempt("array append", lambda: a.append(4))
    attempt("array pop", lambda: print(a.pop()))
    attempt("array frombytes", lambda: a.frombytes(b""))
    ffi.release(p)
    ffi.release(raw)
    a.append(4)
    print(a.tolist())
    f = array("f", [0.5, 1.5])
    q = ffi.from_buffer("float *", f)
    q[0] = 2.5
    print(f.tolist())
    ffi.memmove(a, f, 8)
    print(a.tolist()[2:])


def main() -> None:
    raw = bytearray(18)
    p = ffi.from_buffer("uint32_t[]", raw)
    print(p, len(p), ffi.sizeof(p))
    p[1] = 0x01020304
    print(raw)
    raw[0] = 255
    print(p[0], p[1], [x for x in ffi.buffer(p)[:6]])
    resized(raw)
    print(raw, p[0])
    small = ffi.from_buffer("uint8_t[3]", raw)
    whole = ffi.from_buffer(raw)
    whole[2] = b"!"
    print(small, small[2], len(whole), whole)
    first = ffi.from_buffer("uint16_t *", raw)
    print(first, first[0] == small[0] + small[1] * 256)
    attempt("too small", lambda: print(ffi.from_buffer("uint32_t[5]", raw)))
    empty = ffi.from_buffer("uint32_t[]", bytearray())
    print(empty, len(empty))
    for c in [p, p]:
        ffi.release(c)
    ffi.release(small)
    ffi.release(whole)
    print(p, small)
    attempt("append", lambda: raw.append(1))
    ffi.release(first)
    raw.append(1)
    print(len(raw), words(raw), words(raw))
    raw.append(2)
    print(len(raw), raw[:8])

    pixels: list[u32] = [u32(i * 0x01010101) for i in range(200)]
    q = ffi.new("uint32_t[]", pixels)
    print(q, len(q), q[0], q[199], all(q[i] == pixels[i] for i in range(200)))
    pixels[0] = u32(9)
    print(q[0])
    octets: list[u8] = [u8(1), u8(255)]
    shorts: list[i16] = [i16(-3)]
    wide: list[u16] = [u16(1), u16(65535)]
    halves: list[f32] = [f32(1.5)]
    huge: list[u64] = [u64(2**64 - 1)]
    big: list[u32] = [u32(70000)]
    print(ffi.new("uint8_t[]", octets)[1], ffi.new("int16_t[4]", shorts)[0])
    print(
        ffi.new("int[]", wide)[1],
        ffi.new("float[]", halves)[0],
        ffi.new("double[]", halves)[0],
    )
    print(ffi.new("uint64_t[]", huge)[0], ffi.new("double[]", halves)[0])
    attempt("one past", lambda: print(ffi.new("int64_t[]", huge)))
    attempt("narrow", lambda: print(ffi.new("uint16_t[]", big)))
    attempt("too many", lambda: print(ffi.new("uint16_t[1]", wide)))
    cells = bytearray(12)
    with_c = ffi.from_buffer("int32_t[]", cells)
    lib.tiny_fill(with_c, 3, 7)
    print(
        cells,
        lib.tiny_sum(with_c, 3),
        lib.tiny_checksum(ffi.from_buffer("unsigned char[]", cells), 12),
    )
    arrays()


main()
