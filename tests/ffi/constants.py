"""snakehead.ffi: the integer constants and enums of a cdef, compiled and under CPython's cffi
(tests/ffi_test.py compares the output)."""
from _tiny_constants import ffi, lib


def name_of(color: int) -> str:
    if color == lib.TINY_RED:
        return "red"
    if color == lib.TINY_GREEN:
        return "green"
    if color == lib.TINY_BLUE:
        return "blue"
    return "?"


def no_integers() -> None:
    print(lib.TINY_RATIO, lib.TINY_THIRD, lib.TINY_CHAR, lib.TINY_YES + 1)
    print(ffi.string(lib.TINY_NAME), ffi.string(lib.TINY_WORDS, 3), lib.TINY_NAME == lib.TINY_NAME)
    print(lib.TINY_TRANSIENT, lib.TINY_TRANSIENT == ffi.cast("tiny_free_fn", -1))


def main() -> None:
    print(lib.TINY_MAX, lib.TINY_MASK, lib.TINY_LOW, lib.TINY_VERSION, lib.TINY_HUGE, lib.TINY_BYTE, lib.TINY_FLAGS)
    print(lib.TINY_STATIC, lib.TINY_RED, lib.TINY_GREEN, lib.TINY_BLUE, lib.TINY_UP, lib.TINY_DOWN, lib.TINY_SIDE)
    print(lib.TINY_LETTER, lib.TINY_LAST, lib.TINY_VERSION | lib.TINY_MASK)
    print(name_of(0), name_of(lib.tiny_next(0)), name_of(lib.tiny_next(lib.TINY_GREEN)), name_of(-3))
    print(lib.tiny_turn(lib.TINY_UP), lib.tiny_turn(8) == lib.TINY_UP)
    xs = ffi.new("int[TINY_MAX]", [i for i in range(lib.TINY_MAX)])
    print(xs, lib.tiny_total(xs), ffi.sizeof("tiny_dir[4]"))
    c = ffi.new("enum tiny_color *", lib.TINY_GREEN)
    d = ffi.new("tiny_dir[3]", [1, -1])
    print(c, c[0], d, list(d))
    try:
        print(lib.tiny_next(-1))
    except OverflowError as e:
        print(e)
    try:
        print(lib.tiny_next(2**32))
    except OverflowError as e:
        print(e)
    try:
        print(lib.tiny_turn(2**31))
    except OverflowError as e:
        print(e)
    try:
        d[2] = 2**31
    except OverflowError as e:
        print(e)
    no_integers()


if __name__ == "__main__":
    main()
