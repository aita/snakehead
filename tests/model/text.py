# SPDX-License-Identifier: MIT
"""Random operations on str (tests/model_test.py): four strs that grow in place, are sliced,
split, joined and searched, with ASCII and non-ASCII text."""

from rng import Rng, ascii_of, steps

PIECES: list[str] = [
    "a", "b", "ab", "aa", "aba", " ", "  ", "\t", "\n", "\r\n", ",", ", ", "é", "ß", "ñé", "漢", "漢字", "😀", "a😀b",
    "\u0301", "\u2028", "\x1c", "\x85", "\xa0", "\u3000", "İ", "Σ", "ΑΣ", "ǆ", "ﬃ", "0", "12", "٣", "²", "_", "-", "+1", "x" * 17,
    "é" * 33, "abc" * 25, "\x00", "\x7f", "'", '"', "\\", "{", "}", "Hello World", "",
]


def piece(r: Rng) -> str:
    if r.chance(20):
        return PIECES[r.below(len(PIECES))] + PIECES[r.below(len(PIECES))]
    return PIECES[r.below(len(PIECES))]


def bound(r: Rng, n: int) -> int:
    k = r.below(12)
    if k == 0:
        return -(2**63)
    if k == 1:
        return 2**64 + 3
    if k == 2:
        return 2**62
    return r.between(-n - 3, n + 3)


def show(s: str) -> str:
    if len(s) > 300:
        return ascii_of(s[:40]) + "..." + str(len(s)) + "..." + ascii_of(s[-40:]) + str(checksum(s))
    return ascii_of(s)


def checksum(s: str) -> int:
    h = 0
    for ch in s:
        h = (h * 31 + ord(ch)) & 0xFFFFFFFF
    return h


def shows(xs: list[str]) -> str:
    return "[" + ", ".join([show(x) for x in xs[:50]]) + "]" + str(len(xs))


def step(r: Rng, regs: list[str]) -> str:
    i = r.below(4)
    s = regs[i]
    n = len(s)
    op = r.below(60)
    if n > 5000:
        regs[i] = s[r.below(n):][:200]
        return "cut " + show(regs[i])
    if op < 8:
        s += piece(r)
        old = regs[i]
        regs[i] = s
        return "grow " + show(s) + show(old)
    if op == 8:
        t = s
        for _ in range(r.below(40)):
            t += piece(r)
        s += piece(r)
        regs[(i + 1) % 4] = t
        regs[i] = s
        return "grow many " + show(t) + show(s)
    if op == 9:
        for _ in range(r.below(4)):
            s += s
        regs[i] = s
        return "double " + show(s)
    if op == 10:
        a = bound(r, n)
        b = bound(r, n)
        regs[i] = s[a:b]
        return f"slice {a} {b} " + show(regs[i])
    if op == 11:
        a = bound(r, n)
        b = bound(r, n)
        c = r.between(-4, 4)
        return f"step {a} {b} {c} " + show(s[a:b:c])
    if op == 12:
        a = bound(r, n)
        return f"index {a} " + show(s[a])
    if op == 13:
        return "reversed " + show(s[::-1])
    if op == 14:
        k = r.between(-1, 5)
        return f"split None {k} " + shows(s.split(None, k)) + shows(s.rsplit(None, k)) + shows(s.split())
    if op == 15:
        p = piece(r)
        k = r.between(-1, 5)
        return f"split {show(p)} {k} " + shows(s.split(p, k)) + shows(s.rsplit(p, k)) + shows(s.split(p))
    if op == 16:
        return "splitlines " + shows(s.splitlines()) + shows(s.splitlines(True))
    if op == 17:
        xs = s.split(piece(r))
        regs[i] = piece(r).join(xs)
        return "join " + show(regs[i])
    if op == 18:
        p = piece(r)
        q = piece(r)
        regs[i] = s.replace(p, q)
        return f"replace {show(p)} {show(q)} " + show(regs[i])
    if op == 19:
        p = piece(r)
        q = piece(r)
        k = r.between(-2, 6)
        return f"replace {show(p)} {show(q)} {k} " + show(s.replace(p, q, k))
    if op in (20, 21):
        p = piece(r)
        return f"find {show(p)} {s.find(p)} {s.rfind(p)} {s.count(p)} {p in s} {s.startswith(p)} {s.endswith(p)}"
    if op in (22, 23):
        p = piece(r)
        a = bound(r, n)
        b = bound(r, n)
        return (f"find {show(p)} {a} {b}: {s.find(p, a, b)} {s.rfind(p, a, b)} {s.count(p, a, b)}"
                f" {s.startswith(p, a, b)} {s.endswith(p, a, b)} {s.find(p, a)} {s.rfind(p, a)}")
    if op == 24:
        p = piece(r)
        return f"index {show(p)} {s.index(p)} {s.rindex(p)}"
    if op == 25:
        p = piece(r)
        return "strip " + show(s.strip(p)) + show(s.lstrip(p)) + show(s.rstrip(p)) + show(s.strip()) + show(s.lstrip()) + show(s.rstrip())
    if op == 26:
        p = piece(r)
        x, y, z = s.partition(p)
        pre, mid, post = s.rpartition(p)
        return f"partition {show(p)} " + shows([x, y, z, pre, mid, post])
    if op == 27:
        return "case " + shows([s.upper(), s.lower(), s.title(), s.capitalize(), s.swapcase(), s.casefold()])
    if op == 28:
        return (f"is {s.isdigit()} {s.isdecimal()} {s.isnumeric()} {s.isalpha()} {s.isalnum()} {s.isupper()} {s.islower()}"
                f" {s.istitle()} {s.isprintable()} {s.isidentifier()} {s.isspace()} {s.isascii()}")
    if op == 29:
        w = r.between(-2, n + 9)
        f = "é*漢"[r.below(3)]
        return f"pad {w} " + shows([s.zfill(w), s.center(w, f), s.ljust(w, f), s.rjust(w, f), s.center(w)])
    if op == 30:
        t = regs[r.below(4)]
        return f"compare {s < t} {s <= t} {s == t} {s != t} {s > t} {s >= t} {hash(s) == hash(t)}"
    if op == 31:
        k = r.between(-1, 4)
        regs[i] = s * k
        return f"times {k} " + show(regs[i])
    if op == 32:
        return "repr " + ascii_of(repr(s))[:400]
    if op == 33:
        p = piece(r)
        return "affix " + show(s.removeprefix(p)) + show(s.removesuffix(p))
    if op == 34:
        return "tabs " + show(s.expandtabs(r.between(-1, 9)))
    if op == 35:
        e = s.encode()
        assert e.decode() == s
        a = bound(r, len(e))
        return "decode " + repr(len(e)) + show(e[a:].decode("utf-8", "replace")) + show(e[:a].decode("utf-8", "ignore"))
    if op == 36:
        return "encode " + repr(s.encode("ascii", "backslashreplace"))[:300] + repr(s.encode("latin-1", "replace"))[:300]
    if op == 37:
        w = r.below(30)
        k = r.below(12)
        return "format " + show(f"{s:é^{w}.{k}}") + show(f"{s:>{w}}") + show(f"{s!r:.{k}}") + show(f"{s:.{k}s}|")
    if op == 38:
        out: list[str] = []
        for ch in s[:60]:
            out.append(str(ord(ch)))
        return "chars " + " ".join(out) + f" {checksum(s)}"
    if op == 39:
        a = bound(r, n)
        b = bound(r, n)
        t = s[a:b]
        u = t + piece(r)
        v = t + piece(r)
        regs[(i + 1) % 4] = u
        regs[(i + 2) % 4] = v
        return "fork " + shows([t, u, v])
    if op == 40:
        return f"int {int(s)}"
    if op == 41:
        return f"float {float(s)}"
    if op == 42:
        t = "".join(sorted([ch for ch in s]))
        return "sorted " + show(t) + show(min([ch for ch in s])) + show(max([ch for ch in s]))
    if op == 43:
        p = piece(r)
        q = piece(r)
        return f"starts {s.startswith((p, q))} {s.endswith((p, q))}"
    if op == 44:
        t = regs[(i + 1) % 4]
        regs[i] = s + t + s
        return "sum " + show(regs[i])
    if op == 45:
        table = str.maketrans("ab漢", "éx ", "é ")
        return "translate " + show(s.translate(table))
    if op == 46:
        d: dict[str, int] = {}
        for ch in s:
            d[ch] = d.get(ch, 0) + 1
        return "count " + ascii_of(str(d))[:300]
    if op < 50:
        # reads at scattered places of a text that has just grown (the offsets kept for long text)
        out = []
        for _ in range(6):
            a = r.between(-n - 1, n + 1)
            out.append(s[a:a + 1])
            s += piece(r)
            out.append(s[-2:])
        regs[i] = s
        return "scatter " + shows(out)
    if op < 53:
        regs[i] = "".join([piece(r) for _ in range(r.below(20))])
        return "new " + show(regs[i])
    regs[i] += regs[r.below(4)]
    return "add " + show(regs[i])


def main() -> None:
    seed, order = steps()
    regs = ["", "abc", "漢字é", "x"]
    for n in order:
        r = Rng(seed, n)
        try:
            line = step(r, regs)
        except (ValueError, IndexError, UnicodeError) as e:
            line = f"{type(e).__name__}: {ascii_of(str(e))[:200]}"
        print(n, line)


main()
