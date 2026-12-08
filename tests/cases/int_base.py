"""int(s, base): CPython's bases 2 to 36, and 0 with a 0x/0o/0b prefix. A digit of
another base, a prefix that does not name the base and a base-0 leading zero are a ValueError,
with CPython's message; a constant base outside 0 and 2 to 36 is rejected when compiling
(tests/rejects/int_base_range.py), and another base is checked at run time."""
from typing import Final

BASE: Final = 16


def base_zero(s: str) -> int:
    return int(s, 0)


def parse(s: str, base: int) -> int:
    return int(s, base)


def main() -> None:
    for s in ["ff", "FF", "0xff", "0X_1", "1_0", " f "]:
        print(repr(s), int(s, BASE))
    for s in ["101", "0b101", "0B_1_0", "0b1_0"]:
        print(repr(s), int(s, 2))
    print(int("777", 8), int("0o777", 8), int("z", 36), int("Z", 36))
    print(int("0b1", 16))   # b is a hex digit, not a prefix
    for s in ["0x10", "0b10", "0o17", "10", "0", "00", "0_0", " 0x_1 "]:
        print(repr(s), base_zero(s))
    print(int(" 0xFF ", 16), int("-ff", 16), int("+0x1f", 0), int("-0b101", 0))
    print(int("0x7fffffffffffffff", 16), int("-0x8000000000000000", 0))
    print(int("ff", base=BASE), int("0x10", base=0))
    print(parse("ff", 16), parse("0x10", 0))
    try:
        print(parse("10", 1))
    except ValueError as e:
        print("value", e)
    for s in ["8", "0b2", "0x", "1__0", "_1", "0x_", "0123", "0o7"]:
        try:
            print(int(s, 0) if s != "0o7" else int(s, 16))
        except ValueError as e:
            print("value", e)


if __name__ == "__main__":
    main()
