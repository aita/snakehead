"""snakehead.ffi (tier 1 step 1): a cdef that does not match the header does
not build (tests/ffi_test.py): tiny.h's tiny_flags is uint32_t and its tiny_load returns int.
Without the check, tiny_flip(5000000000) would wrap where cffi raises OverflowError."""
from _tiny_drift import lib


def main() -> None:
    print(lib.tiny_flip(5000000000))
    print(lib.tiny_load())


if __name__ == "__main__":
    main()
