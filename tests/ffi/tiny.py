"""snakehead.ffi (tier 1 step 1): every scalar C type of the first step
against a library the test builds (tiny.c), through a cffi module (tiny_build.py), as CPython's
cffi calls it (tests/ffi_test.py)."""
from _tiny import lib


def main() -> None:
    print(lib.tiny_add_i8(100, 27), lib.tiny_add_i8(100, 28), lib.tiny_add_i8(-128, -1))
    print(lib.tiny_add_u8(200, 55), lib.tiny_add_u8(200, 56), lib.tiny_add_u8(255, 0))
    print(lib.tiny_add_i16(32767, 1), lib.tiny_add_u16(65535, 2))
    print(lib.tiny_add_i32(2**31 - 1, 1), lib.tiny_add_u32(2**32 - 1, 1))
    print(lib.tiny_add_i64(2**62, 2**62), lib.tiny_add_i64(-(2**62) * 2, -1))
    print(lib.tiny_mul_u64(2**31, 2**31), lib.tiny_mul_u64(3, 5))
    print(lib.tiny_twice(21), lib.tiny_negate(42), lib.tiny_negate(-7))
    print(lib.tiny_uint(4000000000), lib.tiny_ulong(7), lib.tiny_short(-32768), lib.tiny_schar(-100))
    print(lib.tiny_half(3.0), lib.tiny_half(1e-3))
    print(lib.tiny_mix(3, 0.5, 10), lib.tiny_mix(-2, 1.25, -(2**40)))
    print(lib.tiny_not(True), lib.tiny_not(False))
    print(lib.tiny_flip(0), lib.tiny_flip(4294967295))
    lib.tiny_store(41)
    lib.tiny_store(lib.tiny_load() + 1)
    print(lib.tiny_load())


if __name__ == "__main__":
    main()
