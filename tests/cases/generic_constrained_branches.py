# In a body checked for each constraint, `isinstance(x, str)` of a value of the type parameter is
# known, and only the branch that runs is checked, as mypy checks it. The functions are called
# before their definitions, by a generic class's methods too, and have default values.


class Text[S: (str, bytes)]:
    def __init__(self, s: S) -> None:
        self.s: S = s

    def plain(self) -> str:
        return decoded(self.s)

    def part(self, a: int) -> S:
        return cut(self.s, a)

    def code(self, i: int) -> int:
        s = self.s
        if not isinstance(s, str):
            return s[i]
        return ord(s[i])


def ends[S: (str, bytes)](s: S) -> S:
    return cut(s, 0, 1) + cut(s, len(s) - 1)


def cut[S: (str, bytes)](s: S, a: int, b: int = 1000) -> S:
    return s[a:b]


def decoded[S: (str, bytes)](s: S) -> str:
    if isinstance(s, str):
        return s
    return s.decode("latin-1")


def encoded[S: (str, bytes)](like: S, s: str) -> S:
    if isinstance(like, bytes):
        return s.encode("latin-1")
    else:
        return s


def kind[S: (str, bytes, int)](s: S) -> str:
    if isinstance(s, (bytes, bytearray)):
        return "bytes " + s.hex()
    elif isinstance(s, str):
        return "str " + s.upper()
    return "int"


def main() -> None:
    print(Text("abc").plain(), Text(b"abc").plain(), Text("abc").part(1), Text(b"abc").part(2))
    print(Text("abc").code(1), Text(b"abc").code(1))
    print(ends("hello"), ends(b"hello"), encoded("", "xé"), encoded(b"", "xé"))
    print(kind("a"), kind(b"a"))


main()
