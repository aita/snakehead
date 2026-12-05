"""bytes and bytearray: literals, constructors, operators, iteration and printing."""


def show(label: str, b: bytes) -> None:
    print(label, b, len(b))


def total(b: bytes) -> int:
    s = 0
    for x in b:
        s += x
    return s


def main() -> None:
    a = b"hello"
    show("a", a)
    print(a[0], a[-1], a[1:3], a[::-1], a[::2])
    print(b"\x00\x7f\xff\t\n\r\\'\"")
    print(b"it's", b'say "hi"', b"both ' and \"")
    print(repr(a), str(a))
    print(a == b"hello", a != b"hellp", a < b"help", b"ab" <= b"abc", b"b" > b"abc")
    print(a + b" world", a * 2, 3 * b"ab", a * 0)
    print(104 in a, b"ell" in a, b"" in a, b"xyz" not in a)
    print(total(a))
    print(bytes(4), bytes([65, 66, 67]), bytes((1, 2)), bytes(), bytes(bytearray(b"xy")))
    print(bytes("héllo", "utf-8"), bytes("abc", encoding="ascii"), "é".encode("latin-1"))
    print("snake 🐍".encode(), "abc".encode("ascii"))
    print(hash(b"") == 0, hash(b"abc") == hash(bytes([97, 98, 99])))
    if a:
        print("non-empty")
    if not b"":
        print("empty")
    print(bool(b""), bool(b"x"))
    keys: dict[bytes, int] = {b"one": 1, b"two": 2}
    keys[b"three"] = 3
    print(keys[b"two"], b"one" in keys, len(keys), keys)
    blobs: list[bytes] = [b"x", b"yy", b"zzz"]
    print(blobs, [len(b) for b in blobs])
    print(list(b"abc"), f"{a!r}", f"[{a.decode()}]")

    ba = bytearray(b"abc")
    print(ba, len(ba), ba[1], ba[1:], ba == b"abc", b"abc" == ba)
    ba.append(100)
    ba.extend(b"ef")
    ba.extend([103, 104])
    ba[0] = 65
    ba[1] += 1
    print(ba)
    print(ba.pop(), ba.pop(0), ba)
    ba.insert(0, 122)
    ba.insert(100, 121)
    ba.insert(-1, 120)
    print(ba)
    ba.remove(122)
    ba.reverse()
    print(ba)
    c = ba.copy()
    c.clear()
    print(c, ba)
    ba += b"!!"
    print(ba)
    ba *= 2
    print(ba)
    del ba[0]
    del ba[1:3]
    del ba[::2]
    print(ba)
    ba[0:2] = b"XYZ"
    print(ba)
    ba[::2] = bytes(len(ba[::2]))
    print(ba)
    ba[:] = b""
    print(ba, bytearray(3), bytearray([1, 2]), bytearray("ü", "utf-8"))
    print(ba + b"x", bytes(b"q") + bytearray(b"r"))
    for x in bytearray(b"AB"):
        print(x)
    s = b"x"
    s += b"y"
    s *= 3
    print(s)


if __name__ == "__main__":
    main()
