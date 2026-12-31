# The results of bytes' methods and the reprs of containers, at the edges of how the runtime makes them: nothing, one byte
# (an object that all share), 32 places and more, texts about 128 and 256 bytes long.
import base64
import binascii


def shown(s: str) -> str:
    return s.encode("ascii", "backslashreplace").decode("ascii")


def bytes_edges() -> None:
    for s in (b"", b"a", b"A", b"aB", b"\xe9z", b"abc" * 100):
        print(s.upper(), s.lower(), s.hex(), len(s.hex()))
    for n in (0, 1, 2, 31, 32, 33, 70):
        s = b"x-" * n
        for new in (b"", b"y", b"long one"):
            print(n, new, [len(s.replace(b"-", new, k)) for k in (-1, 0, 1, 31, 32, 33)], s.replace(b"-", new)[-9:])
        print(s.replace(b"x-", b""), s.replace(b"x-", b"q", 40)[:50], s.replace(b"", b"."[:n], 3)[:9])
    print(b"ab".replace(b"b", b""), b"ab".replace(b"ab", b"c"), b"".replace(b"", b"n"), b"".replace(b"a", b"n"), b"aaa".replace(b"aa", b"b"))
    for s in (b"", b" ", b"a", b" a b  c ", b"a,b,,c,", b",", b"\t\n x\x0b\x0cy \r"):
        print(s.split(), s.split(None, 0), s.split(None, 1), s.split(None, 2), s.split(b","), s.split(b",", 0), s.split(b",", 1), s.split(b",,", 5))
    lists: list[list[bytes]] = [[], [b""], [b"", b""], [b"z"], [b"ab"], [b"a", b"", b"c"], [b"", b"k", b""]]
    for parts in lists:
        print(b"".join(parts), b",".join(parts), b", ".join(parts))


def bytearray_edges() -> None:
    for s in (bytearray(), bytearray(b"a"), bytearray(b"a b,C a")):
        print(s.upper(), s.lower(), s.hex(), s.split(), s.split(b","), s.split(b" ", 1), s.replace(b"a", b"zz"), s.replace(b"a", b"", 1))
        print(s.join([b"1", b"2"]), s.join([bytearray(b"3"), bytearray(b"4")]), b"-".join([s, s]))
    kept = bytearray(b"same")
    other = kept.replace(b"q", b"r")
    other.append(33)
    print(kept, other, kept.upper(), kept)


def codecs() -> None:
    for n in range(9):
        s = bytes(range(250, 250 + min(n, 6))) + b"ab"[: max(0, n - 6)]
        t = base64.b64encode(s)
        print(t, base64.b64decode(t) == s, binascii.b2a_base64(s), binascii.b2a_base64(s, newline=False))
    for t in (b"", b"QQ==", b"QUI=", b"QUJD", b"QUJDRA==", b"QU JD", b"QUJD\n"):
        print(t, base64.b64decode(t))
    for bad in (b"QQ=", b"Q", b"QUJDR"):
        try:
            print(base64.b64decode(bad))
        except binascii.Error as e:
            print(bad, e)
    for u in ("", "a", "\xe9", "\xe9a", "\xff" * 5 + "z" * 300):
        b = u.encode("latin-1")
        print(len(b), b.decode("latin-1") == u, len(b.decode("latin-1")), shown(b.decode("latin-1")[:9]), b.decode("latin-1")[-1:].upper())


def reprs() -> None:
    texts = ["", "'", '"', "'\"", "a\n\t\\", "\x00\x7f\xa0é", "\U0001f600x", "it's", "\ud800"]
    for n in (125, 126, 127, 128, 129, 254, 255, 256, 257, 600):
        texts += ["a" * n, "é" * (n // 2) + "'", "\n" * n]
    for t in texts:
        print(len(repr(t)), shown(repr(t))[-30:], repr(t) == str([t])[1:-1], str({t: t}) == "{" + repr(t) + ": " + repr(t) + "}")
    print(shown(str(texts[:9])), shown(str((texts[4], 5, 2.5, True))))
    print([0, -1, 2**61, 2**62, -(2**62), 2**63, 10**30], [0.0, -0.0, 1e16, 1e-7, float("inf"), float("nan")], {3: 1.5}, {7})


class Named:
    def __init__(self, name: str) -> None:
        self.name = name

    def __repr__(self) -> str:
        if self.name == "bad":
            raise ValueError("no repr")
        return f"<{self.name}>"


def objects() -> None:
    xs: list[Named | None] = [Named("a long name of an object"), None, Named("")]
    print(xs, (xs[0], 1), {"k": xs[0]})
    try:
        print([Named("good"), Named("bad"), Named("never")])
    except ValueError as e:
        print("ValueError", e)


bytes_edges()
bytearray_edges()
codecs()
reprs()
objects()
