# SPDX-License-Identifier: MIT
"""The generated C++ stays readable (docs/design/readable-cpp.md): measured on the golden files
(tests/golden), which golden_test.py keeps the same as what the compiler writes.

- **Windows.** Of every three Python statements that follow each other in a function, the share whose C++ is at most
  six lines (blank lines, comments and lone braces not counted): what one sees at a glance beside the program. By the
  source maps (.snkmap). Typed and dynamic code apart; neither may fall under its WINDOWS
  by more than SLACK_WINDOWS.
- **Words.** What a function does for the runtime (SNK_KEEP, SNK_CHECK, SNK_GC, ...) stands behind its statement, or on a
  line of its own two levels further in: never at a statement's own indentation, but in a function's head.
- **Long lines.** The share of the lines over 100 columns may not rise over LONG_LINES by more than SLACK_LINES.

    python tests/readability_test.py            # compare with the numbers below
    python tests/readability_test.py --show     # and the files that are worst

The numbers are a ratchet: a change that makes one better by more than that sets it here (the test says so), so that
it stays. They are shares, not counts, so that a new test program does not fail them.
"""
from __future__ import annotations

import argparse
import re
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GOLDEN = ROOT / "tests" / "golden"

# about these shares or more, in percent: of the typed code, and of the files with operations of dynamic code
# (py::dyn::), each of which is a call with boxes around it. Apart, so that new programs of the one kind do not move the other's.
WINDOWS = {'typed': 47.3, 'dynamic': 22.1}   # (dynamic: 25.8 over the programs of 486f1f38d, 23.1 over those of 4a2f323a9; the cases since are dense)
LONG_LINES = 35.0   # about so many of 100,000 lines, or fewer (28.6 without the modules of a library's Enums, which each program has a copy of; 25.9 without match_many_tuples, whose cases are one within another)
# how far a share may move without a word, either way: a new test program changes them a little
SLACK_WINDOWS, SLACK_LINES = 0.5, 3.0

WIDTH = 100
WORD = re.compile(r"SNK_(KEEP|KEEP_AS|KEEP_MOVED|DROP|CHECK|CHECK_GC|GC|GC_POLL|GC_WITH|GC_BIG|GC_BIG_WITH|POLL|PASS|LEAVE_CHECK|LEAVE_PASS|LEAVE_POLL"
                  r"|ROOTS|ROOTS_IN|ROOTS_GROUPS|ROOTS_GROUPS_IN)\(|snakehead::expect_|snakehead::shadow::(root|unroot|safe_point|root_moved)\w*[<(]")
# the line before a word of a function's head
HEAD = re.compile(r"\{$|SNK_(DEF|DEF_RECURSIVE|DEF_LEAF|LIB_DEF|LIB_DEF_RECURSIVE|LIB_FRAME|PART_OF|ROOTS\w*)\(")
BRACE = re.compile(r"[{}]|\};?|\} else \{")


def counted(line: str) -> bool:
    s = line.strip()
    return s != "" and not s.startswith("//") and not BRACE.fullmatch(s)


def windows(smap: Path) -> Counter[tuple[str, str]]:
    """Of a program's functions, those of typed files and of dynamic ones apart: the windows of three statements ("all"), and
    those of at most six lines ("small")."""
    out: Counter[tuple[str, str]] = Counter()
    files: list[tuple[Path, list[int], list[tuple[int, int]]]] = []
    for line in smap.read_text(encoding="utf-8").splitlines():
        what, _, rest = line.partition(" ")
        if what == "file":
            name = rest.split(" ")[0]
            path = smap.parent / name
            if not path.exists():
                path = smap.parent / "stdlib" / smap.stem / name
            files.append((path, [], []))
        elif what == "f":
            span = rest.split(" ")
            files[-1][2].append((int(span[0]), int(span[1])))
        elif what.isdigit() and files:
            files[-1][1].append(int(what))
    for path, records, functions in files:
        if not path.name.endswith(".impl.cpp") or not functions:
            continue
        text = path.read_text(encoding="utf-8")
        kind = "dynamic" if "py::dyn::" in text else "typed"
        lines = text.splitlines()
        for first, last in functions:
            at = sorted(r for r in records if first <= r <= last)
            sizes = [sum(counted(x) for x in lines[a - 1:b - 1]) for a, b in zip(at, at[1:] + [last + 1])]
            for i in range(len(sizes) - 2):
                out[kind, "all"] += 1
                out[kind, "small"] += sum(sizes[i:i + 3]) <= 6
    return out


def misplaced(lines: list[str]) -> list[int]:
    """The lines that start with a word but do not stand two levels further in than the statement after them (three,
    than the brace or the label that ends their block)."""
    # the lines as statements: number, indentation, text, those that go on a statement's last line left out
    code: list[tuple[int, int, str]] = []
    going_on = False
    for i, x in enumerate(lines):
        s = x.strip()
        if s == "":
            continue
        if not going_on:
            code.append((i + 1, len(x) - len(x.lstrip()), s))
        starts_word = WORD.match(s) is not None or HEAD.match(s) is not None
        going_on = (starts_word or going_on) and not s.endswith((";", "{"))
    out: list[int] = []
    for k, (n, indent, s) in enumerate(code):
        if WORD.match(s) and not (k > 0 and HEAD.match(code[k - 1][2])):
            after = next((c[1] for c in code[k + 1:] if not (WORD.match(c[2]) and c[1] == indent)), 0)
            if indent - after not in (8, 12):
                out.append(n)
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    ap.add_argument("--show", action="store_true", help="the files with the most long lines")
    ap.add_argument("--golden", type=Path, default=GOLDEN)
    args = ap.parse_args()
    failed = False
    seen: Counter[tuple[str, str]] = Counter()
    for smap in sorted(args.golden.rglob("*.snkmap")):
        seen += windows(smap)
    shares = {kind: round(100 * seen[kind, "small"] / max(seen[kind, "all"], 1), 1) for kind in WINDOWS}
    long: Counter[str] = Counter()
    wrong: list[str] = []
    all_lines = 0
    for path in sorted(p for p in args.golden.rglob("*") if p.suffix in (".cpp", ".cppm", ".hpp")):
        name = path.relative_to(args.golden).as_posix()
        text = path.read_bytes().replace(b"\r", b"")
        split = text.split(b"\n")
        all_lines += len(split)
        over = sum(len(line) > WIDTH for line in split)
        if over:
            long[name] = over
        wrong += [f"{name}:{n}" for n in misplaced(text.decode("utf-8").split("\n"))]
    lines = round(100_000 * sum(long.values()) / max(all_lines, 1), 1)
    for kind, wanted in WINDOWS.items():
        print(f"windows of three statements in at most six lines, {kind} code: {shares[kind]:.1f}% of {seen[kind, 'all']} ({wanted}% wanted)")
    print(f"words at a statement's indentation: {len(wrong)}")
    print(f"lines over {WIDTH} columns: {lines:.1f} of 100,000, {sum(long.values())} in all ({LONG_LINES} wanted)")
    if args.show:
        for name, n in long.most_common(15):
            print(f"  {n:5d} {name}")
    if any(shares[kind] < wanted - SLACK_WINDOWS for kind, wanted in WINDOWS.items()):
        failed = True
        print("FAIL: fewer statements are seen at a glance")
    if wrong:
        failed = True
        print("FAIL: " + ", ".join(wrong[:10]))
    if lines > LONG_LINES + SLACK_LINES:
        failed = True
        print("FAIL: more long lines")
    if any(shares[kind] > wanted + SLACK_WINDOWS for kind, wanted in WINDOWS.items()) or lines < LONG_LINES - SLACK_LINES:
        failed = True
        print(f"FAIL: better than the numbers in this file: set WINDOWS = {shares} and LONG_LINES = {lines:.1f}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
