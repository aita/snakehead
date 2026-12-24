# SPDX-License-Identifier: MIT
"""Times re's functions on common patterns, compiled by Snakehead and under CPython (bench/re/compare.py).

One line for each: name, how many matches it found (to compare), the best time of five in ms.
"""
import re
import sys
import time
from collections.abc import Callable

LINE = "The quick brown fox (id=1234) jumps over 'the lazy dog' at 2024-05-17 10:22:33, foo.bar@example.com; x = y + 42;\n"
WIDE = "The 素早い茶色の狐 (id=1234) は怠け者の犬を飛び越える at 2024-05-17 10:22:33, foo.bar@example.com; é = y + 42;\n"


def timed(name: str, f: Callable[[], int]) -> None:
    best = 1e9
    n = 0
    for _ in range(5):
        t = time.perf_counter()
        n = f()
        best = min(best, time.perf_counter() - t)
    print(name, n, f"{best * 1e3:.3f}", sep="\t")


def finditer_all(p: re.Pattern[str], text: str) -> int:
    n = 0
    for m in p.finditer(text):
        n += m.end() - m.start()
    return n


def groups_all(p: re.Pattern[str], text: str) -> int:
    n = 0
    for m in p.finditer(text):
        n += len(m.group(1))
    return n


def match_lines(p: re.Pattern[str], lines: list[str]) -> int:
    n = 0
    for line in lines:
        m = p.match(line)
        if m is not None:
            n += len(m.group())
    return n


def search_lines(p: re.Pattern[str], lines: list[str]) -> int:
    n = 0
    for line in lines:
        if p.search(line):
            n += 1
    return n


def tokens(p: re.Pattern[str], text: str) -> int:
    n = 0
    for m in p.finditer(text):
        kind = m.lastgroup
        if kind == "name":
            n += 1
        elif kind == "number":
            n += 2
    return n


def upper(m: re.Match[str]) -> str:
    return m.group().upper()


def compile_all(patterns: list[str]) -> int:
    n = 0
    for p in patterns:
        re.purge()
        n += re.compile(p).groups
    return n


def main() -> None:
    size = int(sys.argv[1]) if len(sys.argv) > 1 else 2000
    for name, line in (("ascii", LINE), ("wide", WIDE)):
        text = line * size
        lines = text.splitlines()
        for label, pattern in (("literal", "fox|狐"), ("literal one", "lazy"), ("absent", "zzz"), ("words", r"\w+"), ("digits", r"\d+"),
                               ("email", r"[\w.]+@[\w.]+"), ("date", r"(\d{4})-(\d\d)-(\d\d)"), ("alternatives", "dog|fox|cat"),
                               ("ignore case", "(?i)the"), ("quoted", r"'[^']*'"), ("boundaries", r"\b\w{5}\b"),
                               ("lazy", r"\(.*?\)"), ("line", r"(?m)^.*42;$"), ("spaces", r"\s+"), ("lookbehind", r"(?<=\()\w+"),
                               ("repeat of a group", r"(?:[a-z]+ )+"), ("negated", r"[^\s]+")):
            p = re.compile(pattern)
            timed(f"{name} finditer {label}", lambda: finditer_all(p, text))
        pair = re.compile(r"(\w+)\s*=\s*(\w+)")
        timed(f"{name} group(1)", lambda: groups_all(pair, text))
        timed(f"{name} findall words", lambda: len(re.findall(r"\w+", text)))
        timed(f"{name} findall pairs", lambda: len(re.findall(r"(\w+)\s*=\s*(\w+)", text)))
        timed(f"{name} split", lambda: len(re.split(r"[ ,;]+", text)))
        timed(f"{name} sub text", lambda: len(re.sub(r"\d+", "#", text)))
        timed(f"{name} sub template", lambda: len(re.sub(r"(\w+)@(\w+)", r"\2 at \1", text)))
        timed(f"{name} sub function", lambda: len(re.sub(r"[a-z]+", upper, text)))
        first = re.compile(r"(\w+) (\w+)")
        timed(f"{name} match of a line", lambda: match_lines(first, lines))
        late = re.compile(r"= (\w) \+")
        timed(f"{name} search of a line", lambda: search_lines(late, lines))
        token = re.compile(r"(?P<number>\d+)|(?P<name>[^\W\d]\w*)|(?P<op>[-+=;:.,()'@])|(?P<space>\s+)")
        timed(f"{name} tokens", lambda: tokens(token, text))
    patterns = [r"(\w+)\s*=\s*(\w+)", r"[^\s]+", r"(?P<year>\d{4})-(?P<month>\d\d)", "dog|fox|cat", r"(?i)[a-z_]\w*", r"'(?:[^'\\]|\\.)*'"]
    timed("compile of six patterns", lambda: compile_all(patterns))


if __name__ == "__main__":
    main()
