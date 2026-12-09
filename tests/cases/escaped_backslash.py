"""An escaped backslash before a letter that starts an escape (\\u, \\x, \\N, \\U) is a backslash and
the letter: in str, bytes, raw, triple-quoted and f-strings, and in this docstring."""


def main() -> None:
    a = "a\\ub"
    print(a, len(a))
    b = "\\x41 \\N{BULLET} \\U0001F600 \\u00e9"
    print(b, len(b))
    c = b"a\\ub \\x41 \\N{x}"
    print(c, len(c))
    d = r"a\\ub \x41 \N{x}"
    print(d, len(d))
    e = """\\u1234
\\x"""
    print(e, len(e))
    f = f"\\u{a}\\x{len(b)}\\N"
    print(f, len(f))
    g = f"\\{a}"
    print(g, len(g))
    h = rb"\\u\x41"
    print(h, len(h))
    i = "\\\u00e9\\\\u"
    print(i, len(i), repr(i))


main()
