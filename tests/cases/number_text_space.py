# SPDX-License-Identifier: MIT
# int() and float() of text: the whitespace they strip is str.isspace()'s less U+001C to U+001F.
def f(s: str) -> None:
    r = ""
    for ch in s:
        r += str(ord(ch)) + " "
    try:
        r += f"int {int(s)} "
    except ValueError:
        r += "int - "
    try:
        r += f"int8 {int(s, 8)} "
    except ValueError:
        r += "int8 - "
    try:
        r += f"float {float(s)} "
    except ValueError:
        r += "float - "
    print(r)


def main() -> None:
    for c in ["\x1c", "\x1d", "\x1e", "\x1f", "\x85", "\xa0", "\u2028", "\u3000", " ", "\t", "\x0b", "\x0c", "\x00", "\x7f", "\u200b"]:
        f(c + "12")
        f("12" + c)
        f("\xa0" + c + "12")
        f(c + "\xa0" + "12")
        f("12" + c + "\xa0")
        f(c + "٣")
        f("+" + c + "3")
        f("٣" + c)
        f(c)


main()
