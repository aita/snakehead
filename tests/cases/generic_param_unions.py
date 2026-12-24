# A constrained type parameter in a union with an instance of a generic class of it: a call gives the
# parameter from either.


class Pattern[S: (str, bytes)]:
    def __init__(self, text: S) -> None:
        self.text: S = text

    def same(self, other: "S | Pattern[S]") -> bool:
        if isinstance(other, Pattern):
            return self.text == other.text
        return self.text == other


def compiled[S: (str, bytes)](p: S | Pattern[S]) -> Pattern[S]:
    if isinstance(p, Pattern):
        return p
    return Pattern(p)


def size[S: (str, bytes)](p: S | Pattern[S], s: S) -> int:
    return len(compiled(p).text) * 100 + len(s)


def first[S: (str, bytes)](p: S | Pattern[S] | None, other: S) -> S:
    if p is None:
        return other
    if isinstance(p, Pattern):
        return p.text[:1]
    return p[:1]


def plain(x: str | bytes | Pattern[str] | Pattern[bytes]) -> int:
    if isinstance(x, str):
        return 1
    if isinstance(x, bytes):
        return 2
    return 3


def main() -> None:
    a = compiled("xy")
    b = compiled(b"xyz")
    print(a.text, b.text, compiled(a) is a, compiled(b).text)
    print(size("ab", "c"), size(a, "cde"), size(b"abc", b""), size(b, b"q"))
    print(a.same("xy"), a.same(Pattern("x")), b.same(b"xyz"), b.same(b))
    print(first(None, "z"), first(a, "z"), first(b"pq", b"z"), first(b, b"z"))
    print(plain("a"), plain(b"a"), plain(a), plain(b))
    u: str | Pattern[str] = a
    print(compiled(u) is a)


main()
