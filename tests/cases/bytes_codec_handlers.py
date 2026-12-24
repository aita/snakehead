"""Codec error handlers: "ignore", "replace", "backslashreplace",
"surrogateescape" and "surrogatepass" for utf-8, ascii and
latin-1, given as a literal and as a value the program computes; Snakehead's results agree with
CPython's. "strict" still raises the codec's error, which the test catches."""


def decoded(b: bytes, enc: str, errors: str) -> None:
    try:
        print("decode", enc, errors, repr(b.decode(enc, errors)))
    except UnicodeDecodeError as e:
        print("decode", enc, errors, e.start, e.end)


def encoded(s: str, enc: str, errors: str) -> None:
    try:
        print("encode", enc, errors, repr(s.encode(enc, errors)))
    except UnicodeEncodeError as e:
        print("encode", enc, errors, e.start, e.end)


def main() -> None:
    broken = [b"a\xffb", b"\xe2\x82", b"\xe2(\xa1", b"\xed\xa0\x80", b"\xff\xff", b"a\xed\xb2\x80b\xed\xb0"]
    for b in broken:
        for enc in ["utf-8", "ascii"]:
            for errors in ["ignore", "replace", "backslashreplace", "surrogateescape", "surrogatepass", "strict"]:
                decoded(b, enc, errors)
    for s in ["caf\xe9", "a" + chr(0xD800) + "b", "caf€", chr(0xDC80) + "x" + chr(0xDCFF) + chr(0xDC41), "long enough to be ascii " + chr(0xDCE9)]:
        for enc in ["utf-8", "ascii", "latin-1"]:
            for errors in ["ignore", "replace", "backslashreplace", "surrogateescape", "surrogatepass", "strict"]:
                encoded(s, enc, errors)
    # latin-1's decoder meets no error: a handler it does not know is not looked up, as in CPython
    bogus = "bog" + "us"
    print("latin-1 decode", repr(b"\xff".decode("latin-1", bogus)))
    # as literals too (Snakehead compiles these to the codec named when the program runs)
    print(repr("caf\xe9".encode("ascii", "ignore")))
    print(repr("caf\xe9".encode("ascii", "replace")))
    print(repr("caf€".encode("latin-1", "backslashreplace")))
    print(repr(b"a\xffb".decode("utf-8", "ignore")))
    print(repr(b"a\xffb".decode("utf-8", "replace")))
    print(repr(b"a\xffb".decode("utf-8", "backslashreplace")))
    print(repr(b"a\xffb".decode("ascii", "replace")))
    print(repr(b"abc".decode("ascii", "strict")))
    # the same handlers given when the program runs
    for errors in ["ign" + "ore", "repl" + "ace", "backslash" + "replace"]:
        decoded(b"a\xffb", "utf-8", errors)
        decoded(b"a\xffb", "ascii", errors)
        encoded("caf\xe9", "ascii", errors)
        encoded("caf€", "latin-1", errors)


if __name__ == "__main__":
    main()
