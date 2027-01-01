# snakehead: mode=python
"""A compiled pattern and a match held in fields, lists and names of any type: every method and attribute, and the errors."""
import re
p = re.compile(r"(?P<a>\w)(\d)?")
ps = [p, None, 3]
def show(f, *a):
    try: r = f(*a)
    except Exception as e: r = type(e).__name__ + ": " + str(e)
    print(r)
p = ps[0]
show(p.match, 3); show(p.match, b"x"); show(p.sub, lambda m: 3, "ab"); show(p.sub, lambda m: None, "ab.")
m = p.search("..x"); show(m.group, 5); show(m.group, "zz"); show(m.group, 1.5); show(m.group, 0, "a", 2)
show(m.groups); show(m.groups, "-"); show(m.groupdict); show(lambda: m[2]); show(lambda: m.re is p)
show(lambda: (m.pos, m.endpos, m.lastindex, m.lastgroup, m.string, m.regs, m.start("a"), m.end(2)))
show(m.expand, r"<\1\g<a>>"); show(repr, m); show(repr, p); show(type, m); show(lambda: (type(p).__name__, p.flags, p.groups, dict(p.groupindex)))
show(re.compile, 3); show(lambda: re.compile(p, re.I)); show(lambda: re.compile(p) is p); show(lambda: re.compile("q") is re.compile("q"))
show(lambda: isinstance(p, re.Pattern)); show(lambda: isinstance(m, re.Match)); show(lambda: bool(m))
show(re.compile, "("); show(lambda: re.compile("a", re.I | re.M)); show(lambda: re.compile("A", re.I).findall("aAb"))
show(lambda: re.compile(rb"\d+").findall(b"1 22")); show(lambda: re.compile(b"a").sub(b"x", bytearray(b"aba"))); show(lambda: re.compile(b"a").match("a"))
show(lambda: p.split("a1b2")); show(lambda: p.findall("a1b2c")); show(lambda: re.findall(r"\d", "a1b2")); show(lambda: re.split(",", "a,b,c", maxsplit=1))
show(lambda: p.sub(r"\2", "a1b", count=1)); show(lambda: re.subn("a", "b", "aaa", 2)); show(lambda: re.escape("a.b")); show(lambda: re.sub("a", lambda m: "é", "ñañ"))
show(lambda: {p: 1}[re.compile(r"(?P<a>\w)(\d)?")]); show(lambda: p == re.compile("a")); show(lambda: [m.span() for m in p.finditer("a1 b")])
show(lambda: re.match("a", "b") or "none"); show(lambda: p.match("abc", 1).span()); show(lambda: p.match("abc", pos=2, endpos=3).group())
try: re.compile("*")
except re.error as e: print(e, e.pos, e.msg, e.pattern)
