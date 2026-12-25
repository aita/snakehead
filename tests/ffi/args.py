"""snakehead.ffi (tier 1 step 1): an int argument that does not fit its C
type is cffi's OverflowError, with cffi's message, at the line of the call (tests/ffi_test.py
runs `args.py WHAT N` compiled and under CPython and compares; the error is left
uncaught here; tests/ffi/constants.py catches it)."""
import sys

from _tiny import lib


def main() -> None:
    what = sys.argv[1]
    n = int(sys.argv[2])
    print("calling", what, n)
    if what == "i8":
        print(lib.tiny_add_i8(n, 0))
    elif what == "u8":
        print(lib.tiny_add_u8(n, 0))
    elif what == "i16":
        print(lib.tiny_add_i16(0, n))
    elif what == "u32":
        print(lib.tiny_add_u32(n, 0))
    elif what == "i32":
        print(lib.tiny_add_i32(0, n))
    elif what == "i64":
        print(lib.tiny_add_i64(n, 0))
    else:
        print(lib.tiny_twice(n))


if __name__ == "__main__":
    main()
