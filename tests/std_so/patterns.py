"""What re's engine is asked through Pattern and Match: groups of every number, spans, bytes, texts past ASCII, a purge between."""
import re


def show(m: re.Match[str] | None) -> None:
    if m is None:
        print("None")
    else:
        print(m.group(), m.span(), m.groups(), m.lastindex, m.lastgroup, [m.start(i) for i in range(m.re.groups + 1)], [m.end(i) for i in range(m.re.groups + 1)])


for pattern, text in [(r"(a)(b)?(c)?(d)?(e)?", "abce"), (r"(?P<x>\d+)-(?P<y>\w+)", "é 12-日本 3-4"), (r"(a|ab)(c|bcd)(d*)", "abcd"), (r"\b\w+\b$", "one two"), (r"(?i)É+", "xéÉé"),
                      (r"(?=(\w+))\1:", "abc:"), (r"(?<=é)b", "ébb"), (r"^$", ""), (r"(x)|(y)|(z)", "z"), (r"(?>a+)b", "aaab"), (r"((((((a))))))", "a")]:
    show(re.search(pattern, text))
    show(re.match(pattern, text))
    show(re.fullmatch(pattern, text))
    print(len(re.findall(pattern, text)), [m.span() for m in re.finditer(pattern, text)], re.split(pattern, text), re.subn(pattern, "<\\g<0>>", text))
    for found in re.findall(pattern, text):
        print(repr(found) if isinstance(found, str) else "groups")
    for m in re.finditer(pattern, text):
        show(m)
p = re.compile(rb"(\d+)(?:,(\d+))?")
b = p.search(b"\xff 12,34 5")
assert b is not None
print(b.groups(), b.span(2), p.findall(b"1 2,3"), p.sub(rb"[\1]", b"1 2,3"))
q = re.compile("a*")
for i in range(5):
    for j in range(i, 5):
        show(q.search("baac", i, j))
def many() -> None:
    kept: list[re.Match[str]] = []
    for i in range(3000):
        m = re.compile(f"({i % 40})(x)?").search(f"--{i % 40}--")
        assert m is not None
        kept.append(m)
        if i % 1000 == 0:
            re.purge()
    print(sum(k.start() for k in kept), len({k.group(1) for k in kept}))


many()


def upper(m: re.Match[str]) -> str:
    inner = re.sub("l", "L", m.group())   # (the engine again, while its caller goes on)
    return inner + str(len(re.findall("[a-z]", inner)))


print(re.sub(r"\w+", upper, "hello all worlds"))


def fails(m: re.Match[str]) -> str:
    raise KeyError(m.group())


try:
    re.sub("b", fails, "abc")
except KeyError as e:
    print(repr(e))
try:
    re.compile("(a")
except re.error as e:
    print(e, e.pos)
re.sub("c", fails, "abc")
