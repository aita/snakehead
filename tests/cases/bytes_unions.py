# bytes and bytearray in unions, and as constraints of a type parameter.


class Box:
    def __init__(self, v: str | bytes | None) -> None:
        self.v = v

    def size(self) -> int:
        if self.v is None:
            return -1
        if isinstance(self.v, str):
            return len(self.v)
        return len(self.v) * 10


def kind(x: int | str | bytes | bytearray | None) -> str:
    if x is None:
        return "None"
    if isinstance(x, bytes):
        return f"bytes {x!r} {len(x)}"
    if isinstance(x, bytearray):
        x.append(33)
        return f"bytearray {x!r}"
    if isinstance(x, str):
        return "str " + x
    return f"int {x + 1}"


def either(x: str | bytes) -> bool:
    return isinstance(x, (str, bytes))


def flip(x: str | bytes) -> str | bytes:
    if isinstance(x, str):
        return x.encode()
    return x.decode()


def matched(x: int | bytes | bytearray | str) -> str:
    match x:
        case bytes():
            return "b" + x.hex()
        case bytearray(b):
            return f"ba{len(b)}"
        case str(s):
            return s
        case int():
            return "i"


def default(x: bytes | None = None) -> int:
    return -1 if x is None else len(x)


def optional(n: int) -> bytes | None:
    return None if n == 0 else bytes([64 + n])


def join[T: (str, bytes)](a: T, b: T) -> T:
    return a + b


def first[T: (str, bytes)](a: T, n: int) -> T:
    return a[:n]


def same[T: (str, bytes)](a: T, b: T) -> bool:
    return a == b


def shown[T: (str, bytes)](a: T) -> str:
    return f"{a!r}:{len(a)}"


class Text[S: (str, bytes)]:
    def __init__(self, s: S) -> None:
        self.s: S = s

    def cut(self, a: int, b: int) -> S:
        return self.s[a:b]

    def twice(self) -> "Text[S]":
        return Text(self.s + self.s)

    def starts(self, p: S) -> bool:
        return self.s.startswith(p)

    def __len__(self) -> int:
        return len(self.s)


def main() -> None:
    ba = bytearray(b"xy")
    for x in (kind(1), kind("a"), kind(b"a\x00"), kind(b""), kind(ba), kind(None)):
        print(x)
    print(ba)
    print(Box("abc").size(), Box(b"abc").size(), Box(None).size(), Box(b"").size())
    print(either("a"), either(b""), flip("é"), flip(b"abc"))
    xs: list[str | bytes] = ["a", b"b", b"", ""]
    print(xs, [flip(x) for x in xs])
    print(xs == ["a", b"b", b"", ""], xs[0] == xs[1], xs[0] == "a", xs[1] == b"b")
    o = optional(1)
    print(o, optional(0), optional(0) is None)
    if o is not None:
        print(o[0], o + b"!")
    print(matched(b"az"), matched(bytearray(b"az")), matched("s"), matched(3))
    print(default(), default(b""), default(b"abc"))
    print(join("a", "b"), join(b"a", b"b"), first("hello", 2), first(b"hello", 2))
    print(same("a", "a"), same(b"a", b"b"), shown("a"), shown(b"a"))
    t = Text("abc")
    b = Text(b"abc")
    print(t.cut(1, 3), b.cut(1, 3), len(t.twice()), b.twice().s, t.starts("ab"), b.starts(b"b"))
    d: dict[str, str | bytes] = {"s": "x", "b": b"x"}
    print(d, d["b"])


main()
