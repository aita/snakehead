"""snakehead.ffi (tier 1 step 1): a function the cdef declares and the
library does not have is a weak symbol, an AttributeError at the line of the call
(tests/ffi_test.py; with CPython's cffi the extension would not link)."""
from _tiny_missing import lib


def main() -> None:
    print(lib.tiny_load())
    print(lib.tiny_absent())


if __name__ == "__main__":
    main()
