"""With big integers off (int = "native"), a constant int operation that does not fit in 64 bits
wraps modulo 2**64, as int arithmetic does (SPEC.md 3.3, 8.1 item 20): a cpython-diff warning
at each such operation, where CPython gives a larger int; one silenced; none where the value
fits. With them on (the default) each is exact and nothing is warned: tests/cases/int_big.py.
warnings_test: no-bigint"""
from typing import Final

SHIFTED: Final = 1 << 64
POWER: Final = 2**64
TOP: Final = 2**63 - 1
FITS: Final = -(2**63)


def main() -> None:
    print(SHIFTED, POWER, TOP, FITS)
    print(TOP + 1, -(-TOP - 1), (-TOP - 1) // -1)
    print(3 * 2**62)  # snakehead: ignore[cpython-diff]
    y = TOP
    y += 2**64
    print(y + 2**64, y * (1 << 64))


if __name__ == "__main__":
    main()
