"""snakehead.ffi (tier 1 step 1): the C runtime's scalar functions through a
cffi module (crt_build.py), as CPython's cffi calls them (tests/ffi_test.py compares the
output)."""
from _crt import ffi, lib  # noqa: F401  (ffi: cdata, step 2)


def total(n: int) -> int:
    s = 0
    for i in range(-n, n + 1):
        s += lib.abs(i)
    return s


def main() -> None:
    print(lib.abs(-5), lib.abs(7), lib.abs(0))
    print(lib.labs(-123456), lib.llabs(-(2**62)))
    print(lib.sqrt(2.0), lib.sqrt(16.0))
    print(lib.pow(2.0, 10.0), lib.pow(2.0, 0.5))
    print(lib.floor(-2.5), lib.floor(3.75))
    print(lib.sqrtf(2.0))
    x: int = lib.abs(-40) + 2
    y: float = lib.sqrt(x * 1.0)
    print(x, y)
    print(total(1000))


if __name__ == "__main__":
    main()
