# SPDX-License-Identifier: MIT
"""Write the tables of stdlib/unicodedata.py: stdlib/snakehead_unicode_data.py (the properties) and stdlib/snakehead_unicode_names.py (the names).

    python tools/unicodedata_tables.py           # rewrite the files
    python tools/unicodedata_tables.py --check   # exit 1 when they are not what this writes

Run with CPython 3.14: the tables are its unicodedata's own answers, each read back here as the module reads it and compared. The names that
lookup() takes besides each character's own (the aliases and the named sequences) cannot be listed by asking it: they are taken from the
file as it is, and what each stands for is asked again.

Numbers are written in base 90, by the characters from # to ~ without the backslash, so that a table is a plain str. A Final str whose
name nothing reads is not in a program: one that asks for category() alone has no names.)
"""

from __future__ import annotations

import argparse
import re
import sys
import unicodedata as u
from collections import Counter
from collections.abc import Callable
from fractions import Fraction
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "stdlib" / "snakehead_unicode_data.py"
NAMES = ROOT / "stdlib" / "snakehead_unicode_names.py"

DIGITS = "".join(chr(c) for c in range(35, 127) if c != 92)[:90]
PAGE = 128
# the code points that the tables hold: those below, and the tags and variation selectors of plane 14
PLAIN = 0x32400
SPECIAL = range(0xE0000, 0xE0200)
WIDE, NONE, PRIVATE = 0x323FD, 0x1FFFD, 0xE000   # one unassigned of planes 2 and 3, one of another, one for private use

HEAD = '''# SPDX-License-Identifier: MIT AND Unicode-3.0
"""{doc}
Written by tools/unicodedata_tables.py from CPython {version}'s unicodedata (Unicode {unidata}): not to be edited.
"""

from typing import Final

'''


def number(n: int, width: int) -> str:
    out = ""
    for _ in range(width):
        n, d = divmod(n, 90)
        out = DIGITS[d] + out
    assert n == 0
    return out


def place(c: int) -> int:
    """stdlib/unicodedata.py's _place"""
    if c < PLAIN:
        return c
    if c in SPECIAL:
        return c - SPECIAL.start + PLAIN
    if c & 0xFFFE == 0xFFFE:
        return 0x1FFFE
    if c >= 0xF0000:
        return PRIVATE
    return WIDE if c < 0x40000 else NONE


def literal(name: str, text: str, width: int = 110) -> str:
    """A str over lines"""
    if len(text) <= width:
        return f'{name}: Final = "{text}"\n'
    lines = [text[i : i + width] for i in range(0, len(text), width)]
    return f"{name}: Final = (\n" + "".join(f'    "{x}"\n' for x in lines) + ")\n"


def trie(name: str, of: Callable[[int], str]) -> str:
    """A letter for each code point: the page of each 128 in NAME_AT, two digits each, and the pages in NAME"""
    values = [of(c) for c in range(PLAIN)] + [of(c) for c in SPECIAL]
    for c in range(0x110000):
        assert values[place(c)] == of(c), hex(c)
    pages: dict[str, int] = {}
    at = ""
    for p in range(0, len(values), PAGE):
        at += number(pages.setdefault("".join(values[p : p + PAGE]), len(pages)), 2)
    return literal(name + "_AT", at) + literal(name, "".join(pages))


def letters(name: str, of: Callable[[str], object], start: list[object]) -> str:
    """A trie of a property with a few values, and the values by their letters"""
    found = Counter(of(chr(c)) for c in range(0x110000))
    values = start + sorted(v for v in found if v not in start)  # type: ignore[type-var]
    of_value = {v: DIGITS[i] for i, v in enumerate(values)}
    shown = '"' + " ".join(map(str, values)) + '"'
    return f"{name}_VALUES: Final = {shown}\n" + trie(name, lambda c: of_value[of(chr(c))])


def runs(of: Callable[[int], Fraction | None]) -> str:
    """start,count,value of the characters whose numbers go up by one"""
    out: list[tuple[int, int, Fraction]] = []
    for c in range(0x110000):
        v = of(c)
        if v is None:
            continue
        if out and out[-1][0] + out[-1][1] == c and out[-1][2] + out[-1][1] == v:
            out[-1] = (out[-1][0], out[-1][1] + 1, out[-1][2])
        else:
            out.append((c, 1, v))
    return " ".join(f"{s:x},{n},{v}" for s, n, v in out)


def numeric(c: int) -> Fraction | None:
    x = u.numeric(chr(c), None)
    if x is None or chr(c).isdecimal():
        return None
    f = Fraction(x).limit_denominator(1000)
    assert f.numerator / f.denominator == x, hex(c)
    return f


def digit(c: int) -> Fraction | None:
    x = u.digit(chr(c), None)
    return None if x is None or chr(c).isdecimal() else Fraction(x)


def decompositions() -> str:
    """code point, tag, how many, and the code points: a tag's letter, "#" canonical and composed again, "$" canonical alone"""
    tags = ["canonical", "alone"]
    out = ""
    for c in range(0x110000):
        d = u.decomposition(chr(c)).split()
        if not d or 0xAC00 <= c < 0xD7A4:
            continue
        if d[0][0] == "<":
            tag = d.pop(0)
            if tag not in tags:
                tags.append(tag)
        else:
            tag = "canonical" if u.normalize("NFC", chr(c)) == chr(c) else "alone"
        out += number(c, 3) + DIGITS[tags.index(tag)] + DIGITS[len(d)] + "".join(number(int(x, 16), 3) for x in d)
    return f'TAGS: Final = "{" ".join(["", ""] + tags[2:])}"\n' + literal("DECOMPOSITIONS", out)


def data() -> str:
    version = ".".join(map(str, sys.version_info[:2]))
    return (HEAD.format(doc="The properties of stdlib/unicodedata.py: a letter for each character in pages of 128, and lists of those that have a value.",
                        version=version, unidata=u.unidata_version)
            + f'DIGITS: Final = "{DIGITS}"\nVERSION: Final = "{u.unidata_version}"\n'
            + letters("CATEGORY", u.category, ["Cn"]) + letters("BIDIRECTIONAL", u.bidirectional, [""])
            + letters("COMBINING", u.combining, [0]) + letters("MIRRORED", u.mirrored, [0]) + letters("WIDTH", u.east_asian_width, ["N"])
            + literal("NUMERIC", runs(numeric)) + literal("DIGIT", runs(digit)) + decompositions())


def names() -> str:
    """The words, the most frequent first; each character's as their numbers, and a space behind it, for each page of 64; the ranges of
    those named by their code points"""
    of = {c: n for c in range(0x110000) if (n := u.name(chr(c), ""))}
    ranges: list[tuple[int, int, str]] = []
    for c, n in list(of.items()):
        if n.endswith(f"-{c:04X}"):
            prefix = n[: -len(f"{c:04X}")]
            if ranges and ranges[-1][1] == c - 1 and ranges[-1][2] == prefix:
                ranges[-1] = (ranges[-1][0], c, prefix)
            else:
                ranges.append((c, c, prefix))
            del of[c]
        elif n.startswith("HANGUL SYLLABLE "):
            del of[c]
    counted = Counter(w for n in of.values() for w in n.split(" "))
    words = sorted(counted, key=lambda w: (-counted[w], w))
    code = {w: word(i) for i, w in enumerate(words)}
    at, text = "", ""
    last = max(of)
    for p in range(0, last + 1, 64):
        here = [of.get(c, "") for c in range(p, p + 64)]
        if any(here):
            at += number(len(text) + 1, 4)
            text += "".join("".join(code[w] for w in n.split(" ")) + " " if n else " " for n in here)
        else:
            at += number(0, 4)
    old = NAMES.read_text(encoding="utf-8") if NAMES.exists() else ""
    listed = "".join(re.findall(r'^    "(.*)"$', old[old.index("\nOTHERS: Final = (") :], re.M)) if "\nOTHERS: Final = (" in old else ""
    others = ";".join(f"{n}={' '.join(f'{ord(c):x}' for c in u.lookup(n))}" for n in (x.partition("=")[0] for x in listed.split(";")) if n)
    return (HEAD.format(doc="The names of stdlib/unicodedata.py.", version=".".join(map(str, sys.version_info[:2])), unidata=u.unidata_version)
            + "# first and last code point, and what stands before it in the name\n"
            + "RANGES: Final = (\n" + "".join(f'    "{a:x},{b:x},{p};"\n' for a, b, p in ranges) + ")\n"
            + literal("WORDS", " ".join(words)) + literal("PAGES_AT", at) + literal("PAGES", text)
            + "# the other names that lookup() takes: aliases and named sequences\n" + literal("OTHERS", others))


ONE, TWO = 40, 85


def word(i: int) -> str:
    """The digits of a word: one where the first is below 40, two below 85, else three"""
    if i < ONE:
        return DIGITS[i]
    i -= ONE
    if i < (TWO - ONE) * 90:
        return DIGITS[ONE + i // 90] + DIGITS[i % 90]
    i -= (TWO - ONE) * 90
    return DIGITS[TWO + i // 8100] + number(i % 8100, 2)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args()
    wrong = 0
    for path, text in ((DATA, data()), (NAMES, names())):
        if path.exists() and path.read_text(encoding="utf-8") == text:
            continue
        if args.check:
            print(f"{path.relative_to(ROOT)} is not what tools/unicodedata_tables.py writes")
            wrong = 1
        else:
            path.write_text(text, encoding="utf-8")
            print(f"wrote {path.relative_to(ROOT)}: {len(text)} bytes")
    return wrong


if __name__ == "__main__":
    sys.exit(main())
