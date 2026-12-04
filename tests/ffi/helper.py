"""snakehead.ffi (tier 1 step 1): a looked-up module calls every function of
its cdef that cffi can call, wherever it is defined: set_source's code, the C runtime, the
library (tests/ffi_test.py compares the output with CPython's cffi)."""
from _tiny_helper import lib


def main() -> None:
    print(lib.tiny_load())
    print(lib.tiny_helper(41))
    print(lib.abs(-7))


if __name__ == "__main__":
    main()
