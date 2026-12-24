"""re's results as a program uses them: m.group() where a str is needed, m.groups() unpacked,
split() and findall() into the types mypy accepts."""

import re
from typing import Any

LINE = re.compile(r"(?P<key>\w+)\s*=\s*(?P<value>[^#]*?)\s*(?:#(?P<note>.*))?$")
PAIR = re.compile(r"(\w)-(\d)")


def shout(s: str) -> str:
    return s.upper()


def parse(line: str) -> tuple[str, str] | None:
    m = LINE.match(line)
    if not m:
        return None
    return m.group("key"), m["value"]


def notes(lines: list[str]) -> dict[str, str]:
    out: dict[str, str] = {}
    for line in lines:
        m = LINE.match(line)
        if m is None:
            continue
        key, value, note = m.groups()
        if note is not None:
            out[key] = note.strip()
        elif value:
            out[key] = "=" + value
    return out


def number(m: re.Match[str]) -> str:
    return str(int(m.group()) * 2)


def total(text: str) -> int:
    n = 0
    for m in re.finditer(r"\d+", text):
        n += int(m.group())
    return n


def groups() -> None:
    m = re.match(r"(?P<y>\d+)-(?P<m>\d+)(-(?P<d>\d+))?", "2026-12")
    assert m is not None
    whole = [m.group(), m.group(0), m[0]]
    print("/".join(whole), shout(whole[0]))
    y, mo = m.group("y", "m")
    print(y, mo, m.group(1, 2, 4), m.group("d"), len(m.group("y", 2)))
    b = re.match(rb"(a)(b)?", b"a")
    if b:
        print(b.group(), b[0], b.group(1, 2), b.groups(b"-"), b.group(2) is None)
    try:
        print(m.group(1, 9))
    except IndexError as e:
        print(e)


def main() -> None:
    groups()
    print(parse("a = 1 # one"), parse("??"), parse("b="))
    print(notes(["a = 1 # one", "b = 2", "c =", "--"]))
    print(re.sub(r"\d+", number, "a1b22"), total("1 22 333"))
    m = re.search(r"(a)|(b)", "xxb")
    assert m is not None
    print(m.group(1), m.group(2), shout(m.group(2)), m.group(2) + "!", len(m[2]))
    for g in m.groups():
        print(g, g is None)
    try:
        print(m.group(1).upper())
    except AttributeError as e:
        print(e)
    try:
        print("x" + m.group(1))
    except TypeError as e:
        print(e)
    print(re.sub("x", m.group(2), "axa"), re.escape(m[2]), re.sub(m[2], "-", "abc"))
    first: str | None = m.group(1)
    print(first or "no", first)
    if m.group(2):
        print("two", m.group(2).upper())
    if m.group(1):
        print("never")
    g2 = m.group(2)
    if g2 and g2 == "b":
        print(g2.upper())
    d = m.groupdict()
    print(d, d.get("x"))
    parts = re.split(r"[,;]\s*", "a, b;c")
    print(parts, parts[0].upper(), [p.strip() for p in parts], "-".join(p for p in parts))
    words: list[str] = re.split(r"\s+", "the quick fox")
    print(sorted(words, key=len), shout(words[0]))
    print("|".join(re.split(r"\s", "a b c")))
    ws: list[str] = re.findall(r"\w+", "one two")
    print(ws, len(ws[0]))
    ps: list[tuple[str, str]] = re.findall(r"(\w)-(\d)", "a-1 b-2")
    print(ps, ps[0][1])
    for k, v in re.findall(r"(\w)-(\d)", "a-1 b-2"):
        print(k, v)
    for w in re.findall("[a-z]+", "ab cd"):
        print(w.upper())
    print(PAIR.findall("a-1 b-2"), PAIR.split("x a-1 y"))
    anys: list[Any] = re.findall("a", "aa")
    print(len(anys), [a for a in anys if isinstance(a, str)])
    print({k: int(v) for k, v in PAIR.findall("a-1 b-2")})
    print(max(int(x) for x in re.findall(r"\d+", "3 10 2")))
    print(sorted(re.finditer(r"\w", "cab"), key=lambda q: q.group())[0].group())


if __name__ == "__main__":
    main()
