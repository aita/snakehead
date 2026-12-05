"""bytes and bytearray methods: codecs, hex, searching, splitting, joining, stripping."""


def describe(data: bytes) -> str:
    return data.hex() + " " + data.decode("latin-1")


def main() -> None:
    raw = "naïve café ☕".encode("utf-8")
    print(raw, raw.decode(), raw.decode("utf-8"), raw.decode(encoding="UTF8"))
    print(
        b"plain".decode("ascii"),
        bytes([233, 255]).decode("latin_1"),
        b"x".decode("utf_8", "strict"),
    )
    print("Ünï".encode("utf-8").decode("latin-1"))
    print(describe(b"\x00\x10\xab\xff"), b"".hex())
    print(bytes.fromhex("de ad BE EF"), bytes.fromhex(""), bytearray.fromhex(" 01 02 "))
    print(bytes.fromhex(b"\x01\xfe".hex()) == b"\x01\xfe")

    s = b"the cat sat on the mat"
    print(
        s.find(b"at"),
        s.find(b"at", 6),
        s.find(b"at", 6, 9),
        s.find(b"dog"),
        s.find(116),
        s.find(b""),
    )
    print(
        s.index(b"on"),
        s.index(115),
        s.count(b"at"),
        s.count(b"t"),
        s.count(97, 0, 10),
        s.count(b""),
    )
    print(s.find(b"at", -4), s.count(b"at", -100, 100))
    print(
        s.startswith(b"the"), s.startswith(b"cat", 4), s.endswith(b"mat"), s.endswith(b"sat", 0, 11)
    )
    print(s.split(), s.split(b" "), s.split(b" ", 2), s.split(b"at"), s.split(maxsplit=1))
    print(b"  a  b \t c\n".split(), b"".split(), b"a,,b,".split(b","), b"  x  ".split(None, 1))
    print(
        b", ".join([b"a", b"b", b"c"]),
        b"".join([]),
        bytearray(b"-").join([bytearray(b"x"), bytearray(b"y")]),
    )
    print(
        s.replace(b"at", b"og"),
        s.replace(b"at", b"", 1),
        b"abc".replace(b"", b"-"),
        b"aaa".replace(b"a", b"bb", 2),
    )
    print(b"  pad \t\n".strip(), b"  pad ".lstrip(), b"  pad ".rstrip(), b"xxpadyx".strip(b"xy"))
    print(b"--x--".lstrip(b"-"), b"--x--".rstrip(b"-"), b"aaa".strip(b"a"))
    print(b"MiXeD 123 \xe9".upper(), b"MiXeD 123 \xc9".lower())

    ba = bytearray(b"Hello, World")
    print(
        ba.find(b"o"),
        ba.count(b"l"),
        ba.upper(),
        ba.lower(),
        ba.split(b", "),
        ba.replace(b"l", b"L"),
    )
    print(
        ba.startswith(b"Hell"),
        ba.endswith(bytearray(b"ld")),
        ba.strip(b"Hd"),
        ba.hex(),
        ba.decode(),
    )
    print(b"o" in ba, 87 in ba, bytearray(b"or") in ba, ba.index(b"W"))
    print(ba[2:5].upper(), bytes(ba[::-1]))

    pieces: list[bytes] = []
    for part in b"k1=v1;k2=v2;k3".split(b";"):
        kv = part.split(b"=")
        if len(kv) == 2:
            pieces.append(kv[1] + b":" + kv[0])
    print(pieces, b"|".join(pieces))
    print(bytes(range(5)), bytearray(range(250, 256)))


if __name__ == "__main__":
    main()
