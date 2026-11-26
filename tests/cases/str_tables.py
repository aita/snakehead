"""str.translate and str.maketrans, str.format_map, lookups in format fields, % with keys,
* widths and tuple values, and tuple indexing: each as CPython gives it."""
from dataclasses import dataclass


@dataclass
class Point:
    x: int
    y: float
    name: str


def label(n: int) -> str:
    print("label", n)
    return f"#{n}"


def pair(a: int) -> tuple[int, str]:
    print("pair", a)
    return (a, label(a))


def translating() -> None:
    t = str.maketrans("abc", "xyz")
    print("aabbcc-d".translate(t))
    print(t)
    drop = str.maketrans("ab", "AB", "c ")
    print("a b c abc".translate(drop))
    print(len(drop), drop[ord("c")] is None)
    words: dict[str, str] = {"é": "e", "ß": "ss", "x": ""}
    w = str.maketrans(words)
    print("ßéxé!".translate(w))
    codes: dict[int, int | None] = {ord("1"): ord("一"), ord("2"): None}
    print("1212-3".translate(codes))
    shout: dict[int, str] = {32: "_", 33: "!!"}
    print("hi there!".translate(shout))
    mixed: dict[int, int | str | None] = {ord("a"): "AA", ord("b"): 66, ord("c"): None}
    print("abcabc".translate(mixed))
    print("cab".translate(str.maketrans(mixed)))
    empty: dict[int, str] = {}
    print("unchanged".translate(empty))


def mapping() -> None:
    d: dict[str, int] = {"a": 1, "b": 22}
    print("{a}+{b}={a!r:>4}".format_map(d))
    names: dict[str, str] = {"who": "world"}
    print("hello {who}! {who:^9}|".format_map(names))
    pts: dict[str, Point] = {"p": Point(3, 1.5, "pt")}
    print("{p.x} {p.y:.2f} {p.name!r}".format_map(pts))
    # a field with a spec inside a spec, as CPython nests them in an f-string
    w = 3
    print(f"[{7:{'>':^1}{w}}]")
    print(f"[{'ab':{'^':{1}}{w * 2}}]")


def lookups() -> None:
    p = Point(3, 2.5, "q")
    xs = [10, 20, 30]
    t = (7, "seven")
    d: dict[str, int] = {"k": 5}
    n: dict[int, str] = {1: "one"}
    print("{0.x} {0.y:6.2f} {1[2]} {1[0]:>4}".format(p, xs))
    print("{t[0]} {t[1]!r} {d[k]} {n[1]}".format(t=t, d=d, n=n))
    print("{0.name[0]} {1[1][2]}".format(p, t))
    pts = [Point(1, 0.5, "a"), Point(2, 1.5, "b")]
    print("{0[1].name} {0[0].x}".format(pts))


def percent() -> None:
    d: dict[str, float] = {"w": 2.5, "h": 10.0}
    print("%(w)s x %(h)6.2f" % d)
    print("%(w)r|%(w)-6s|" % d)
    print("%*d|%-*d|%0*d|" % (5, 3, 4, 7, 6, -42))
    print("%*d|" % (-5, 3))
    print("%.*f|%*.*f|" % (2, 3.14159, 8, 3, 2.71828))
    print("%.*f|" % (-1, 1.5))
    print("%*s|%.*s|%-*s|" % (6, "ab", 2, "abcdef", 4, "x"))
    width = 7
    print("[%*s]" % (width, label(1)))
    t = (1, 2.5)
    print("%d and %.1f" % t)
    names = ("ann", "bob", "cy")
    print("%s, %s and %s" % names)
    print("%d:%s" % pair(4))


def indexing() -> None:
    t = (1, "a", 2.5)
    print(t[0], t[1], t[2], t[-1], t[-3])
    u = (10, 20, 30)
    for i in range(-3, 3):
        print(i, u[i])
    ps = [(1.5, 2), (0.5, 3), (1.5, 1)]
    ps.sort(key=lambda q: (q[0], q[1]))
    print(ps)
    print(sorted(ps, key=lambda q: -q[1]))
    print(sorted(ps), min(ps), max(ps))
    print(sorted([(-0.0, "b"), (0.0, "a"), (-1.5, "z")]))
    best = max(ps, key=lambda q: q[0] * q[1])
    print(best[0] + best[1])
    k = 2
    print(u[k] + u[k - 3])


def main() -> None:
    translating()
    mapping()
    lookups()
    percent()
    indexing()


if __name__ == "__main__":
    main()
