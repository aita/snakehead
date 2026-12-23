"""The whitespace int() and float() take around a number: str.isspace()'s but for U+001C to U+001F,
which str.strip() takes off and a number does not."""


def as_int(s: str) -> str:
    try:
        return str(int(s))
    except ValueError as e:
        return str(e)


def as_base(s: str, base: int) -> str:
    try:
        return str(int(s, base))
    except ValueError as e:
        return str(e)


def as_float(s: str) -> str:
    try:
        return str(float(s))
    except ValueError as e:
        return str(e)


def show(c: str) -> None:
    print(repr(c), c.isspace(), len((c + "5" + c).strip()))
    for s in (c + "5", "5" + c, " " + c + "5 ", c + "\u0665", "5" + c + "5"):   # (U+0665: an Arabic 5)
        print("  ", as_int(s), "|", as_base(s, 16), "|", as_base(s, 0), "|", as_float(s))
    big = "123456789012345678901234567890"
    print("  ", as_int(c + big), "|", as_base(big + c, 16))


def main() -> None:
    for code in (0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x1B, 0x1C, 0x1D, 0x1E, 0x1F, 0x20, 0x85, 0xA0, 0x1680, 0x2003,
                 0x200B, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000):
        show(chr(code))


main()
