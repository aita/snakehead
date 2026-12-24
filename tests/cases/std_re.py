# The module re: its functions, Pattern and Match, of strs and of bytes.
import re


def shown(m: re.Match[str] | None) -> str:
    if m is None:
        return "None"
    return f"{m.span()} {m.groups()} {m.lastindex} {m.lastgroup}"


def functions() -> None:
    print(shown(re.match(r"a(b)?", "abc")), shown(re.match("b", "abc")), shown(re.search("b", "abc")))
    print(shown(re.fullmatch("a|ab", "ab")), shown(re.fullmatch("a", "ab")))
    print(re.sub(r"\s+", " ", "a  b \t\nc"), re.sub("a", "b", "aaa", count=2), re.subn("(?i)B", "x", "abAB"))
    print(re.sub(r"(\w+) (?P<b>\w+)", r"\g<b> \1\n\x\g<0>".replace("\\x", ""), "one two"))
    print(re.split("[,;]", "a,b;c"), re.split("([,;])", "a,b;c"), re.split(",", "a,b,c", maxsplit=1), re.split("x*", "axb"))
    print([m.group() for m in re.finditer(r"\w+", "It's a test")], [m.start() for m in re.finditer("x*", "axb")])
    print(re.escape("a+b=c (d)\n"), re.escape(b"1.5\xff"), re.escape(""))


def the_match() -> None:
    m = re.search(r"(?P<year>\d{4})-(?P<month>\d\d)(-(?P<day>\d\d))?", "on 2024-05, or so")
    assert m is not None
    print(m, m.start(), m.end(), m.span("month"), m.span("day"), m.start(3), m.pos, m.endpos)
    print(m.groups(), m.groups("?"), m.groupdict(), m.groupdict("-"))
    print(m.re.pattern, m.re.groups, m.re.groupindex, m.string, m.regs)
    print(m.expand(r"\g<month>/\1[\4]"), m.lastindex, m.lastgroup)
    for bad in (5, -1):
        try:
            m.start(bad)
        except IndexError as e:
            print(e)
    try:
        m.end("hour")
    except IndexError as e:
        print(e)


def callbacks() -> None:
    def double(m: re.Match[str]) -> str:
        return m.re.pattern + str(m.end())
    n = 3
    print(re.sub("a", double, "banana"), re.sub(r"\d+", lambda m: str(m.end() * n), "a1b22c333"))
    print(re.sub("", "-", "abc"), re.sub("b*", "x", "abc"), re.sub("$", "!", "a\n"))


def wide() -> None:
    text = "naïve café – 日本語 テキスト 😀 end"
    print([m.span() for m in re.finditer(r"\w+", text)])
    print([m.group() for m in re.finditer(r"é|語|😀", text)], shown(re.search("(?<=日本)語", text)))
    print(shown(re.search("(?i)CAFÉ", text)), re.sub("[^\x00-\x7f]", "?", text), re.split("[é–]", text))
    p = re.compile("本.")
    print(shown(p.search(text, 14)), shown(p.search(text, 15)), shown(p.search(text, 0, 15)), shown(p.match(text, 14)))
    print(shown(re.search("^b", "ab")), shown(re.compile("^b").search("ab", 1)), shown(re.compile("a$").search("aab", 0, 2)))
    long = "あ" * 1000 + "x" + "い" * 1000
    print(shown(re.search("x", long)), shown(re.search("い{3}$", long)))


def of_bytes() -> None:
    p = re.compile(rb"(\w+)=(\d*)")
    print(p, p.sub(rb"\2=\1", b"a=1 b=22"), [m.groups() for m in p.finditer(b"a=1 b= \xff=3")])
    m = p.search(b"  key=7")
    if m is not None:
        print(m, m.span(1), m.string, m.re is p, m.lastindex)
    print(re.split(rb"\W", b"a-b c"), re.sub(b"a", lambda m: m.string[:1] * 2, b"cat"), re.subn(b"", b".", b"ab"))


def patterns() -> None:
    p = re.compile("a b # c", re.X | re.I)
    q = re.compile("a b # c", re.X | re.I)
    print(p, p.flags, p == q, p is q, p == re.compile("ab"), hash(p) == hash(q))
    print(re.compile(p) is p, re.I, re.I | re.M | re.S, re.compile("x", re.ASCII), re.compile(b"x"), re.compile("(?m)x").flags)
    d = {p: 1}
    d[q] = 2
    print(len(d), d[p])
    re.purge()
    print(re.compile("a b # c", re.X | re.I) == p)
    try:
        re.compile(p, re.I)
    except ValueError as e:
        print(e)


def errors() -> None:
    for bad in ("(", "a**", "[z-a]", "(?P<1>a)", r"\1", "(?<=a+)b", "a{3,2}", "x\n(y", "*"):
        try:
            re.compile(bad)
        except re.error as e:
            print(repr(bad), e, "|", e.msg, e.pos, e.lineno, e.colno, e.pattern == bad)
    try:
        re.compile(b"a\n\xff(")
    except re.error as e:
        print(e, e.pattern, e.lineno, e.colno)
    try:
        re.sub(b"a", b"\\q", b"a")
    except re.error as e:
        print(e, e.pattern)
    try:
        re.sub("a", r"\2", "a")
    except re.PatternError as e:
        print(e)
    try:
        re.sub("a", r"\g<x>", "a")
    except IndexError as e:
        print(e)
    try:
        re.compile("a", re.L)
    except ValueError as e:
        print(e)


functions()
the_match()
callbacks()
wide()
of_bytes()
patterns()
errors()
