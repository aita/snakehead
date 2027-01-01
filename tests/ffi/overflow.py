"""snakehead.ffi (tier 1 step 1): an unsigned 64-bit result above 2**63 - 1
is that int, as CPython gives it (tests/ffi_test.py; with int = "native" an OverflowError at the
call)."""
from _tiny import lib


def main() -> None:
    print(lib.tiny_mul_u64(2**32, 2**31 - 1))
    print(lib.tiny_u64_max())


if __name__ == "__main__":
    main()
