"""An escaped backslash before a letter that starts an escape (\\u, \\x, \\N, \\U) is a backslash and
the letter: in str, bytes, raw, triple-quoted and f-strings, and in this docstring."""

a = "a\\ub"
b = "\\x41 \\N{BULLET} \\U0001F600 \\u00e9"
c = b"a\\ub \\x41 \\N{x}"
d = r"a\\ub \x41 \N{x}"
e = """\\u1234
\\x"""
f = f"\\u{a}\\x{len(b)}\\N"
g = f"\\{a}"
h = rb"\\u\x41"
i = "\\\u00e9\\\\u"
