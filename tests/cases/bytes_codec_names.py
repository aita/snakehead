"""Codecs named when the program runs: a computed name is looked up as CPython's codec
registry looks it up (its normalisation and aliases); an unknown name, an unknown error handler
met by an error and a NUL in either raise what CPython raises, and can be caught (the messages:
tests/expect/bytes)."""


def encode(s: str, enc: str, errors: str = "strict") -> None:
    try:
        print(enc, s.encode(enc, errors))
    except LookupError as e:
        print(type(e).__name__)
    except UnicodeEncodeError as e:
        print(type(e).__name__)
    except ValueError as e:
        print(type(e).__name__)


def decode(b: bytes, enc: str, errors: str = "strict") -> None:
    try:
        print(enc, b.decode(enc, errors), bytearray(b).decode(encoding=enc, errors=errors))
    except LookupError as e:
        print(type(e).__name__)
    except UnicodeDecodeError as e:
        print(type(e).__name__)
    except ValueError as e:
        print(type(e).__name__)


def main() -> None:
    names = ["utf-8", "UTF8", "  Utf--8 ", "u8", "cp65001", "ascii", "US-ASCII", "646", "ansi_x3.4_1968",
             "iso_646.irv:1991", "latin-1", "Latin_1", "iso-8859-1", "iso.8859.1", "l1", "ibm819", "utf-8\xe9",
             "\xe9utf8", "utf.8", "latin.1", "", "bogus", "\xfctf-8"]
    for enc in names:
        encode("caf\xe9", enc)
        decode(b"caf\xc3\xa9", enc)
    for enc in ["ascii", "latin-1"]:
        encode("caf\u20ac", enc)
    encode("abc", "ascii", "bogus")         # no error met: the handler is not looked up
    encode("caf\xe9", "ascii", "bogus")     # met: unknown error handler
    decode(b"\xff", "utf-8", "bogus")
    decode(b"\xff", "latin-1", "bogus")
    encode("abc", "utf\x008")
    encode("abc", "utf-8", "str\x00ict")
    enc = "latin-1"
    try:
        print(bytes("caf\xe9", enc), bytearray("caf\xe9", enc, "strict"), bytes("x", encoding=enc, errors="strict"))
        bad = "nope"
        print(bytes("caf\xe9", bad))
    except LookupError as e:
        print(type(e).__name__)
    errs = "strict"
    print("caf\xe9".encode("utf-8", errs), b"caf\xe9".decode("latin-1", errs))


if __name__ == "__main__":
    main()
