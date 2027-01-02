# SPDX-License-Identifier: MIT
# snakehead: mode=python
# str() by its parameters' names, and a decoding of nothing, whose encoding is not looked at
def t(f):
    try: print(repr(f()))
    except Exception as e: print(type(e).__name__, e)
class U(str):
    def __str__(self): return "BOK"
b = b"ab"; n = 42; u = U("q")
t(lambda: str(encoding="x")); t(lambda: str(errors="x")); t(lambda: str(object=3)); t(lambda: str(b, encoding="ascii")); t(lambda: str(b, errors="ignore")); t(lambda: str(object=b, encoding="ascii", errors="strict"))
t(lambda: str("", "x")); t(lambda: str("", errors="x")); t(lambda: str(u, "x")); t(lambda: str(n, "x")); t(lambda: str(None, "x")); t(lambda: str(b, "nope")); t(lambda: str()); t(lambda: str(3, foo=1)); t(lambda: str(1, 2)); t(lambda: str(b, 1)); t(lambda: str(1, 2, 3, 4)); t(lambda: str(3, object=3))


b = b""
print(repr(str(b, "nope")), repr(b.decode("nope")), repr(bytearray().decode("nope")), repr(str(b"", "nope")))
def t(x):
    try: print(repr(x.decode("nope")))
    except LookupError as e: print(e)
t(b""); t(b"a")
