"""A str local that grows in place (`s += t`, `s = s + a + b`): what else holds its object, before
or after, keeps its text; and indexing a long str that is not all ASCII."""


from collections.abc import Callable


class Box:
    def __init__(self, text: str) -> None:
        self.text = text


kept: list[str] = []


def keep(s: str) -> str:
    kept.append(s)
    return s


def fail(s: str) -> str:
    kept.append(s)
    if len(s) > 0:
        raise ValueError("no")
    return s


def aliases() -> None:
    s = ""
    for i in range(6):
        s += str(i)
        t = s
        s += "-"
        print(t, s)
    held: list[str] = []
    a = "a"
    for i in range(5):
        a += "b" * i
        held.append(a)
        a += "!"
    print(held, a)
    d: dict[str, int] = {}
    k = "k"
    for i in range(5):
        k += "x"
        d[k] = i
        k += "y"
    print(d, k)
    box = Box(k)
    k += "z"
    print(box.text, k)
    pair = (k, len(k))
    k += "w"
    print(pair, k)


def itself() -> None:
    s = "ab"
    for _ in range(4):
        s += s
        s = s + "|" + s + s[0]
    print(len(s), s[:40], s[-5:], s.count("|"))
    s += s[1:3] + s
    print(len(s), s.count("ba"))


def calls() -> None:
    s = "x"
    for i in range(3):
        s += keep(s)
        s = keep(s) + s
    print(s, kept)
    kept.clear()
    s += "1"
    try:
        s += "2"
        s += fail(s)
    except ValueError:
        s += "3"
    print(s, kept)
    s += "4"
    try:
        s = fail(s)
    except ValueError:
        s += "5"
    print(s, kept)


def final(n: int) -> str:
    s = "f"
    try:
        for i in range(n):
            s += str(i)
            if i == 3:
                return s
    finally:
        s += " and more"
        print("finally", s)
    return s


def grow_param(s: str, n: int) -> str:
    for i in range(n):
        s += chr(65 + i)
    return s


def loops() -> None:
    s = "ab"
    for c in s:
        s += c * 2
    print(s)
    while len(s) < 40 and s != "":
        s += s[len(s) // 2]
    print(s)
    for i in range(3):
        r = ""
        for j in range(i + 2):
            r += str(j)
        kept.append(r)
        r = "again"
        r += "."
        kept.append(r)
    print(kept)
    original = "param"
    print(grow_param(original, 4), original)
    grow = [grow_param(original, n) for n in range(3)]
    print(grow, original)


def closures() -> None:
    s = "c"
    s += "d"
    early: Callable[[], str] = lambda: s
    s += "e"
    print(early(), s)
    fixed = "g"
    fixed += "h"
    later: Callable[[], str] = lambda: fixed
    print(later() + "i", fixed)


def multiplied(n: int) -> None:
    """s *= k gives s another object: what it had to spare is not the new one's."""
    s = "a" * n
    for i in range(3):
        s += "b" * 100
        s *= 0
        s += "c" * 50
        t = "d" * 30
        s += "f" * 60
        s *= 2
        s += "g"
        print(len(s), s, t)


def matched(s: str) -> None:
    s += "b"
    match s:
        case "ab":
            s += "c"
            print("ab", s)
        case other:
            s += "d"
            print(other, s)


def wide() -> None:
    s = ""
    for i in range(700):
        s += "aé日😀"[i % 4]
        if i % 100 == 99:
            print(len(s), s[i], s[i // 2], s[-1], s[-(i // 3) - 1], s[3:9])
    t = s
    s += "end"
    print(len(t), len(s), t[-1], s[-1])
    n = len(t)
    total = 0
    for i in range(0, n, 7):
        total += ord(t[i]) + ord(t[n - 1 - i])
        assert t[i] == t[i : i + 1] == "aé日😀"[i % 4]
    print(total, t[64], t[63], t[128], t[n - 1], t[640:643], t[127:129])
    print(t.find("😀", 500), t.rfind("日", 0, 400), t.count("é", 60, 200), t[600:20:-99])
    u = t + t
    print(len(u), u[n], u[n - 1], u[n + 65], (t * 3)[2 * n + 1])
    j = "・".join([t, "x", t])
    print(len(j), j[n], j[n + 1], j[n + 3], j[-2])
    print(len([c for c in t]), "".join([c for c in t]) == t, [c for c in "añb日"])
    print(("é" * 128)[127], ("é" * 127 + "b")[127], len("é" * 128))


def small() -> None:
    print("".join([]) == "", ",".join(["a"]), "".join(["", "b", ""]), "--".join(["", ""]))
    print("a,b,,c".split(","), ",".split(","), " x  y ".split(), "é,日,a".split(","))
    print([c for c in "hello"], "a\0b".split("\0"), "a\0b"[1] == "\0", len("a\0b" + "\0"))
    print("abc"[1] == "b", "abc"[1] != "b", "b" == "abc"[1], "abc" == "ab" + "", "" == "abc"[3:])


aliases()
itself()
calls()
print(final(2), final(9))
loops()
closures()
multiplied(20)
matched("a")
matched("z")
wide()
small()
