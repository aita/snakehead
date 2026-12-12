# SPDX-License-Identifier: MIT
"""The report of an uncaught exception, compared with CPython's less what SPEC.md 8.1 allows.

normalize() turns a program's stderr into the text the corpus compares (SPEC.md 8, 4.8):

- the caret lines under a source line (`~~~^^^`) are dropped, from CPython's text only: Snakehead
  writes none, and one in its text is a difference (8.1 item 4);
- a file is named by its path from the program's directory (CPython names it by its whole path,
  Snakehead as the program was built; 8.1 item 4);
- in CPython's text, the frames outside the program's own files are dropped with their source
  lines (8.1 item 3, 4.8): the standard library's (contextlib.py), a dataclass's generated
  `__init__` (`<string>`), the support package (cpython-compat/snakehead) and a host's CPython twin (a .py
  beside a .pyi), which Snakehead reports at the call into the host; in Snakehead's, only a frame
  in its own library (stdlib/, python/), which it should not show either, so that any other
  frame it shows is compared;
- a statement over several lines: CPython 3.14 prints each of its lines under the frame, Snakehead
  the first (8.1 item 4): CPython's first alone is compared;
- a path of the program's directory inside a message is made relative to it, in CPython's text;
- an address in text (`<generator object g at 0x7f...>`) is dropped (8.1 item 6);
- the count of `[Previous line repeated N more times]` is not compared in the report of a
  RecursionError: the depth at which it is raised is not CPython's (8.1 item 3).
"""
from __future__ import annotations

import os
import re
from pathlib import Path

FILE_LINE = re.compile(r'^  File "([^"]*)", line (\d+), in (.*)$')
CARET = re.compile(r"^ +[~^]+ *$")
REPEATED = re.compile(r"^  \[Previous line repeated \d+ more times?\]$")
ADDRESS = re.compile(r" at 0x[0-9a-fA-F]+>")
# Snakehead's own library: a frame there in its report is dropped (it shows none, 4.8)
LIBRARY = [Path(__file__).resolve().parent.parent / d for d in ("stdlib", "cpython-compat")]


def own_file(path: str, root: Path) -> str | None:
    """The path of a program's own file from its directory [root], or None for a file outside it
    (a library's, the support package's, `<string>`) or a host's CPython twin."""
    if path.startswith("<"):
        return None
    p = Path(path)
    full = (p if p.is_absolute() else root / p).resolve()
    try:
        rel = full.relative_to(root.resolve())
    except ValueError:
        return None
    if not full.is_file() or full.with_suffix(".pyi").exists():
        return None
    return rel.as_posix()


def snakehead_file(path: str, root: Path) -> str | None:
    """A file of a frame in Snakehead's report: its path from the program's directory where it is
    there, as given otherwise; None in Snakehead's own library."""
    p = Path(path)
    full = (p if p.is_absolute() else root / p).resolve()
    if any(full.is_relative_to(d) for d in LIBRARY):
        return None
    try:
        return full.relative_to(root.resolve()).as_posix()
    except ValueError:
        return path


def normalize(stderr: str, root: Path, cpython: bool) -> str:
    """The report in [stderr] as compared (module docstring); [cpython]: the oracle's text."""
    out: list[str] = []
    rest = [ln for ln in stderr.splitlines() if ln.strip()]
    recursion = bool(rest) and rest[-1].startswith("RecursionError")
    # a path of the program's directory in a message (an AttributeError naming a module's file)
    prefix = str(root.resolve()) + os.sep
    lines = stderr.replace(prefix, "").splitlines() if cpython else stderr.splitlines()
    i = 0
    while i < len(lines):
        line = lines[i]
        m = FILE_LINE.match(line)
        if m:
            own = own_file(m.group(1), root) if cpython else snakehead_file(m.group(1), root)
            # the frame's source line (and, in CPython's text, its caret line)
            body = []
            j = i + 1
            while j < len(lines) and lines[j].startswith("    ") and not FILE_LINE.match(lines[j]):
                if not (cpython and CARET.match(lines[j])):
                    body.append(lines[j])
                j += 1
            if own is not None:
                out.append(f'  File "{own}", line {m.group(2)}, in {m.group(3)}')
                out.extend(body[:1] if cpython else body)
            i = j
            continue
        if REPEATED.match(line) and recursion:
            out.append("  [Previous line repeated N more times]")
        else:
            out.append(ADDRESS.sub(">", line))
        i += 1
    return "\n".join(out)


def has_report(stderr: str) -> bool:
    """Whether stderr holds a traceback (other text there, such as a benchmark's timings, is not
    compared)."""
    return "Traceback (most recent call last):" in stderr


def first_difference(a: str, b: str) -> str:
    """The first line where two normalized reports differ, for the table."""
    al, bl = a.splitlines(), b.splitlines()
    for k in range(max(len(al), len(bl))):
        x = al[k] if k < len(al) else "(end)"
        y = bl[k] if k < len(bl) else "(end)"
        if x != y:
            return f"line {k + 1}: {x.strip()!r}, CPython {y.strip()!r}"
    return ""
