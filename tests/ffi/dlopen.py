"""snakehead.ffi, ffi.dlopen: a C library the program chooses while it runs (tests/ffi_test.py, which
says where it is in TINY_LIBRARY)."""
import os
import sys
from typing import Annotated, Any, TypeAlias

from _tiny_dl import ffi

Tiny: TypeAlias = Annotated[Any, ffi.dlopen]

PATH = os.environ["TINY_LIBRARY"]


def shown(e: BaseException) -> str:
    """An error's text, without the library's path and what the system says after it."""
    text = str(e).replace(PATH, "TINY")
    at = text.find("': ")
    return text if at < 0 else text[:at + 1]


def opened(path: str | None) -> Tiny | None:
    """The library, or None where there is none: the optional library's pattern."""
    try:
        return ffi.dlopen(path)
    except OSError as e:
        print("OSError", shown(e), e.errno)
        return None


def said(n: int) -> int:
    print("argument", n)
    return n


class Holder:
    def __init__(self, lib: Tiny) -> None:
        self.lib = lib
        self.calls = 0

    def add(self, a: int, b: int) -> int:
        self.calls += 1
        n: int = self.lib.tiny_add_i32(a, b)
        return n


def numbers(lib: Tiny) -> None:
    print(lib.tiny_add_i8(-100, 50), lib.tiny_add_u8(200, 55), lib.tiny_add_i64(2**40, 1), lib.tiny_uint(2**32 - 1))
    print(lib.tiny_mul_u64(2**32, 2**31), lib.tiny_u64_max(), lib.tiny_schar(-128))
    print(lib.tiny_half(5.0), lib.tiny_mix(1, 0.5, 10), lib.tiny_not(True), lib.tiny_upper(b"q"), lib.tiny_flip(1))
    lib.tiny_store(77)
    print(lib.tiny_load(), lib.LIMIT, lib.LEAST, lib.TINY_LINE, lib.DL_LESS, ffi.sizeof("tiny_point"), ffi.sizeof("tiny_rgb"))
    for n in (300, -1, 2**70, -(2**70)):
        try:
            print(lib.tiny_add_u8(n, 1))
        except OverflowError as e:
            print("OverflowError", e)
    for n in (200, 2**70):
        try:
            print(lib.tiny_schar(n))
        except OverflowError as e:
            print("OverflowError", e)
    for f in (2**32, -1):
        try:
            print(lib.tiny_flip(f))
        except OverflowError as e:
            print("OverflowError", e)
    try:
        print(lib.tiny_upper(b"two"))
    except TypeError as e:
        print("TypeError", e)


def pointers(lib: Tiny) -> None:
    print(ffi.string(lib.tiny_greeting()), ffi.string(lib.tiny_find(b"a=b", b"=")), lib.tiny_find(b"ab", b"=") == ffi.NULL)
    xs = ffi.new("int32_t[]", [1, 2, 3, 4])
    print(lib.tiny_sum(xs, 4), lib.tiny_sum(xs + 1, 2))
    p = lib.tiny_point_make(3, 4)
    print(p.x, p.y, lib.tiny_point_sum(p), lib.tiny_point_sum({"x": 5, "y": 6}))
    q = ffi.new("tiny_point *", {"x": 1, "y": 2, "history": [7, 8, 9]})
    lib.tiny_point_move(q, 10, 20)
    print(q.x, q.y, list(q.history), ffi.offsetof("tiny_point", "history"))


def enums(lib: Tiny) -> None:
    # enums of a typedef alone, in a struct: what the C compiler takes for one, by its values
    p = ffi.new("dl_paint *")
    p.color = lib.DL_GREEN
    p.way = lib.DL_DOWN
    p.after = 7
    print(ffi.sizeof("dl_paint"), ffi.offsetof("dl_paint", "way"), ffi.offsetof("dl_paint", "after"), p.color, p.way, p.after)
    print(lib.DL_RED, lib.DL_UP, lib.DL_FAR)


def values(lib: Tiny) -> None:
    add = lib.tiny_add_i32
    print(add(3, 4), add is lib.tiny_add_i32, repr(add).startswith("<cdata 'int32_t(*)(int32_t, int32_t)' 0x"))
    fs = [lib.tiny_load, lib.tiny_load]
    print([f() for f in fs])
    # a pointer to one C function, given to another
    print(ffi.cast("int(*)(int, void *)", lib.tiny_add_i32) != ffi.NULL)
    nothing = ffi.cast("int(*)(void)", 0)
    try:
        print(nothing())
    except RuntimeError as e:
        print("RuntimeError", e)


def boxes(lib: Tiny) -> None:
    with ffi.gc(lib.tiny_box_new(5), lib.tiny_box_free) as b:
        print("box", lib.tiny_box_get(b))
    free = lib.tiny_box_free
    c = ffi.gc(lib.tiny_box_new(6), free, 100)
    print("box", lib.tiny_box_get(c))
    ffi.release(c)
    kept = [ffi.gc(lib.tiny_box_new(k), lib.tiny_box_free) for k in range(20)]
    print(sum([lib.tiny_box_get(k) for k in kept]))


def missing(lib: Tiny) -> None:
    # looked up when it is read, before the arguments of its call are evaluated
    try:
        print(lib.tiny_absent())
    except ffi.error as e:
        print("ffi.error", shown(e), type(e), type(e).__name__, isinstance(e, Exception))
    try:
        print(lib.tiny_nowhere(said(0), said(0)))
    except (ValueError, ffi.error) as e:
        print(shown(e))
    try:
        f = lib.tiny_absent
        print(f())
    except Exception as e:
        print(type(e).__module__, shown(e))


def closed(path: str) -> None:
    lib = ffi.dlopen(path)
    print(lib.tiny_add_i32(1, 2))
    ffi.dlclose(lib)
    ffi.dlclose(lib)
    print(str(lib).replace(PATH, "TINY"), lib.LIMIT)
    try:
        lib.tiny_add_i32(said(1), 2)
    except ffi.error as e:
        print("ffi.error", shown(e))


def main() -> None:
    print(opened(PATH + ".none"), opened("no_library_of_this_name_"))
    for path, refused in (("a\0b", "TypeError load_library() argument 1 must be encoded string without null bytes, not str"),
                          (chr(0xDC80), "UnicodeEncodeError 'utf-8' codec can't encode character '\\udc80' in position 0: surrogates not allowed")):
        try:
            print(ffi.dlopen(path))
        except (TypeError, UnicodeEncodeError) as e:
            print(type(e).__name__, e)
        except OSError:
            # cffi on Windows asks the system for a library of that name; the compiled program refuses the name everywhere
            print(refused if sys.platform == "win32" else "OSError")
    lib = opened(PATH)
    if lib is None:
        print("not found")
        sys.exit(1)
    print(repr(lib).replace(PATH, "TINY"), lib is not None, lib in [lib], len({lib: 1}))
    numbers(lib)
    pointers(lib)
    enums(lib)
    values(lib)
    boxes(lib)
    missing(lib)
    h = Holder(lib)
    print(h.add(40, 2), h.calls)
    closed(PATH)
    # another opening of it is another object
    print(ffi.dlopen(PATH) is lib, lib.tiny_load())
    sys.stdout.flush()
    print(ffi.dlopen(PATH + ".none").tiny_load())


if __name__ == "__main__":
    main()
