"""Text and binary data, grouped: str methods, case and character tests, padding, splitting
and joining, translate/maketrans, f-strings, % formatting, str.format and format_map;
bytes construction, methods and codecs; bytearray changes (append, extend, pop, insert,
remove, item and slice assignment, del, +=, *=)."""


def str_ops() -> None:
    s = "Hello, World"
    print(s.upper(), s.lower(), s.capitalize(), s.title(), s.swapcase(), "STRASSE".casefold())
    print(s.strip(), "  x  ".lstrip(), "  x  ".rstrip(), "--x--".strip("-"))
    print(s.find("o"), s.rfind("o"), s.find("z"), s.index("World"), s.rindex("l"), s.count("l"))
    print(s.startswith("Hell"), s.endswith("ld"), s.startswith(("x", "He")), s.endswith(("xx", "ld")))
    print(s.replace("l", "L"), s.replace("l", "L", 2), s.partition(", "), s.rpartition("o"))
    print("a,b,,c".split(","), "a,b,c".rsplit(",", 1), " a  b ".split(), "a b c".split(maxsplit=1))
    print("one\ntwo\r\nthree".splitlines(), "a\nb".splitlines(True))
    print("-".join(["a", "b", "c"]), "abc".zfill(5), "ab".center(6, "*"), "ab".ljust(4, "."), "ab".rjust(4, "."))
    print("a\tb".expandtabs(4), "pre-body".removeprefix("pre-"), "file.py".removesuffix(".py"))
    print("abc".isalpha(), "123".isdigit(), "a1".isalnum(), " \t".isspace(), "abc".isascii(), "Abc".istitle())
    print(len("héllo"), "héllo"[1], "héllo"[::-1], "héllo".upper())
    table = str.maketrans("abc", "xyz")
    print("cab".translate(table), str.maketrans({"a": "1", "b": "2"}))
    print("{} {} {x}".format(1, "a", x=2.5), "{:>5}|{:.2f}|{!r}".format("r", 3.14159, "q"))
    print("{a}-{b}".format_map({"a": "1", "b": "z"}), "%s=%d" % ("n", 7))
    n = 42
    print(f"{n:05d} {n:x} {n:#b} {n:>8} {3.14159:.3f} {'s':^5} {True!r}")


def bytes_ops() -> None:
    b = b"Hello"
    print(b, len(b), b[0], b[-1], b[1:3], b[::-1], b + b"!", b"ab" * 2)
    print(b == b"Hello", b < b"World", 72 in b, b"ell" in b, b"z" not in b)
    print(b.upper(), b.lower(), b.find(b"l"), b.count(b"l"), b.index(b"e"))
    print(b.startswith(b"He"), b.endswith(b"lo"), b.replace(b"l", b"L"), b.split(b"l"), b",".join([b"a", b"b"]))
    print(b"  x  ".strip(), b"xxaxx".strip(b"x"), b.hex(), b.decode())
    print(bytes([72, 105]), bytes(3), bytes("hé", "utf-8"), bytes.fromhex("48 69"))
    print("héllo".encode("utf-8"), "héllo".encode("utf-8").decode("utf-8"))
    print(b"\xff".decode("latin-1"), "abc".encode("ascii"), b"abc".decode("ascii"))


def bytearray_ops() -> None:
    ba = bytearray(b"abc")
    ba.append(100)
    ba.extend(b"ef")
    ba.insert(0, 65)
    print(ba, len(ba), ba[0], ba[-1])
    ba[0] = 90
    ba[1:3] = b"XY"
    print(ba)
    print(ba.pop(), ba.pop(0), ba)
    ba.remove(101)
    print(ba)
    ba.reverse()
    print(ba, ba.hex(), bytes(ba), ba.decode())
    ba += b"!"
    ba *= 2
    print(ba)
    del ba[1:3]
    print(ba)
    cp = ba.copy()
    cp.clear()
    print(ba, cp)
    print(bytearray("hé", "utf-8").decode("utf-8"), bytearray.fromhex("61 62"))


def main() -> None:
    str_ops()
    bytes_ops()
    bytearray_ops()


main()
