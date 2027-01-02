# snakehead: mode=python
"""tomllib: documents of every kind, and random ones, with the errors CPython gives."""

import tomllib

DOCS = [
    "", "a=1", "a = 1\r\nb = 2\r\n", "# c\n[a.b.c]\nd = \"e\"", "a.b = 1\na.c = 2\n[a.d]\n", "[[x]]\n[x.y]\nz=1\n[[x]]\n",
    "s = \"\"\"\nline\\\n   next \\u0041 \\U0001F600\"\"\"", "l = '''\n'raw' \\n'''", "q = \"\"\"a\"\"\"\"", "q2 = '''a'''''",
    "i = [+1, -2, 0x_1, 1_000, 0o17, 0b1_1]", "i = [0xDEAD_beef, 0o17, 0b11, -0]", "f = [1.0, -0.0, 5e+22, 1e1_0, inf, -inf, nan, +nan]",
    "d = [1987-07-05T17:45:00Z, 1987-07-05t17:45:00.1234567+05:45, 1987-07-05 17:45:00-00:00]", "d = 1987-02-30", "t = 24:00:00",
    "t = [00:00:00.5, 23:59:59]", "a = {}", "a = {b = {c = []}, d.e = 1}", "a = {b = 1,}", "a = {b = 1, b = 2}", "a = {b={}, b.c=1}",
    "a = [\n # c\n 1,\n 2,\n]", "a = 1\na = 2", "[a]\n[a]", "a = []\n[[a]]", "[a]\nb.c = 1\n[a.b]", "[a.b]\n[a]\nb.d = 1", "= 1", "a",
    "a =", "a = \"x", "a = 'x\n'", "a = \"\\x\"", "a = \"\\uD800\"", "a = \"\\u12\"", "[a", "[[a]", "a = [1 2]", "a = {b 1}", "a = tru",
    "a = 01", "a = 1.", "a = .1", "a b = 1", "\"\" = 1", "''.'' = 2", "\"a.b\".c = 1", "a = 1 b = 2", "# \x01", "a = \"\x7f\"",
    "a = \"\"\"x", "a = '''x", "\t a \t = \t 1 \t # t\n\n\n", "a-b_c9 = 1", "1234 = 1", "a.'b'.\"c\" = 1", "x = [[1, 2], ['a'], [{}]]",
]

PIECES = ["a", "b", ".", "=", " ", "1", "\n", "[", "]", "{", "}", ",", "\"", "'", "\\", "#", "-", "+", ":", "_", "0x", "e", "T",
          "true", "inf", "2020-01-02", "07:08:09", "\"\"\"", "'''", "u", "Z"]


def run(doc):
    try:
        print(repr(tomllib.loads(doc)))
    except tomllib.TOMLDecodeError as e:
        print("error", e, e.pos, e.lineno, e.colno)
    except ValueError as e:
        print("ValueError", e)


for doc in DOCS:
    run(doc)
state = 7
for n in range(300):
    doc = "a = " if n % 3 == 0 else ""
    for k in range(n % 13 + 1):
        state = (state * 1103515245 + 12345) % 2147483648
        doc += PIECES[(state >> 16) % len(PIECES)]
    print(repr(doc))
    run(doc)
