"""snakehead.ffi: functions of the cdef that the header defines as macros, and C code of set_source's
that calls the library (tests/ffi_test.py compares with CPython's cffi)."""

from _tiny_macros import lib


def main() -> None:
    print(lib.tiny_twice_and(20, 2), lib.tiny_twice_and(0, -5))
    lib.tiny_store_twice(21)
    print(lib.tiny_load())
    print(lib.tiny_add_i8(3, 4), lib.least(7, 4000000000))
    try:
        print(lib.least(-1, 2))
    except OverflowError as e:
        print(e)


main()
