"""What the functions and methods of re give for the patterns and texts given (tests/re_test.py,
which runs it under CPython too).

The arguments are cases of eight: KIND, FLAGS, PATTERN, TEXT, REPL, COUNT, POS, ENDPOS; the pattern,
the text and the replacement as tests/re/code.py takes its pattern. One line for each case,
its parts between tabs.
"""
import re
import sys
from collections.abc import Callable
from typing import Any


def text_of(numbers: str) -> str:
    if not numbers:
        return ""
    return "".join([chr(int(n, 16)) for n in numbers.split(".")])


def shown[S: (str, bytes)](x: S | None) -> str:
    return "None" if x is None else repr(x)


def match_text[S: (str, bytes)](m: re.Match[S] | None, repl: S) -> str:
    if m is None:
        return "None"
    out = [repr(m), str(m.span()), f"{m.pos}:{m.endpos}", str(m.lastindex), str(m.lastgroup), repr(m.group()),
           repr(m.groups()), str(m.regs)]
    d = m.groupdict()
    out.append(repr(d))
    for name in d:
        out.append(f"{name} {shown(m[name])} {m.start(name)} {m.end(name)}")
    for i in range(m.re.groups + 1):
        out.append(f"{shown(m.group(i))} {m.span(i)}")
    if m.re.groups > 1:
        out.append(repr(m.group(1, 0, 2)))
        out.append(repr(m.groups(repl)))
    try:
        out.append(repr(m.expand(repl)))
    except (re.PatternError, IndexError) as e:
        out.append(str(e))
    try:
        out.append(shown(m.group(m.re.groups + 1)))
    except IndexError as e:
        out.append(str(e))
    return "; ".join(out)


def found_text[S: (str, bytes)](p: re.Pattern[S], text: S, pos: int, endpos: int) -> str:
    out: list[str] = []
    xs: list[Any] = p.findall(text, pos, endpos)
    for x in xs:
        if isinstance(x, str):
            out.append(repr(x))
        elif isinstance(x, bytes):
            out.append(repr(x))
        elif isinstance(x, tuple):
            items: list[str] = []
            for y in x:
                if isinstance(y, str):
                    items.append(repr(y))
                elif isinstance(y, bytes):
                    items.append(repr(y))
            out.append("(" + ", ".join(items) + ")")
    return "[" + ", ".join(out) + "]"


def answer[S: (str, bytes)](pattern: S, flags: int, text: S, repl: S, count: int, pos: int, endpos: int,
                            swap: Callable[[re.Match[S]], S]) -> str:
    try:
        p = re.compile(pattern, flags)
    except re.PatternError as e:
        return f"PatternError {e.msg!r} {e} {e.pos} {e.lineno} {e.colno}"
    out = [f"{p!r} {p.flags} {p.groups} {p.groupindex}",
           "match " + match_text(p.match(text, pos, endpos), repl),
           "fullmatch " + match_text(p.fullmatch(text, pos, endpos), repl),
           "search " + match_text(p.search(text, pos, endpos), repl),
           "findall " + found_text(p, text, pos, endpos),
           "finditer " + " ".join([str(m.span()) for m in p.finditer(text, pos, endpos)]),
           "split " + repr(p.split(text, maxsplit=count)),
           "split " + repr(re.split(pattern, text, flags=flags)),
           "swap " + repr(p.subn(swap, text, count=count))]
    try:
        out.append("sub " + repr(p.sub(repl, text)))
        out.append("subn " + repr(re.subn(pattern, repl, text, count=count, flags=flags)))
    except (re.PatternError, IndexError) as e:
        out.append(f"{type(e).__name__} {e}")
    out.append("module " + str([re.match(pattern, text, flags) is None, re.fullmatch(p, text) is None,
                                re.search(pattern, text, flags) is None]))
    out.append("escape " + repr(re.escape(text)))
    return "\t".join(out)


def swap_str(m: re.Match[str]) -> str:
    return "<" + m.group()[::-1] + ">"


def swap_bytes(m: re.Match[bytes]) -> bytes:
    return b"<" + m.group() + b">"


def line(kind: str, flags: int, pattern: str, text: str, repl: str, count: int, pos: int, endpos: int) -> str:
    if kind == "s":
        got = answer(pattern, flags, text, repl, count, pos, endpos, swap_str)
    else:
        got = answer(pattern.encode("latin-1"), flags, text.encode("latin-1"), repl.encode("latin-1"), count, pos, endpos,
                     swap_bytes)
    return got.encode("ascii", "backslashreplace").decode("ascii").replace("\n", "\\n").replace("\r", "\\r")


def main() -> None:
    args = sys.argv
    for i in range(1, len(args), 8):
        print(line(args[i], int(args[i + 1]), text_of(args[i + 2]), text_of(args[i + 3]), text_of(args[i + 4]),
                   int(args[i + 5]), int(args[i + 6]), int(args[i + 7])))


if __name__ == "__main__":
    main()
