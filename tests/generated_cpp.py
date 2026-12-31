# SPDX-License-Identifier: MIT
"""The generated C++ of two versions of a program whose lines have moved, to be compared: its statements without what
follows from where the Python stands (infer_test.py and annotate_test.py, which insert hint lines; golden_test.py and
corpus_test.py check the lines themselves)."""
from __future__ import annotations

import re
from pathlib import Path

NUMBERED = [
    # a function's def line, a test's line, a call's place in the runtime's helpers
    (re.compile(r'\b(SNK_(?:DEF\w*|PART_OF)\("[^"]*", )\d+'), r"\1L"),
    (re.compile(r"\b(SNK_(?:CHECK|CHECK_GC|POLL|GC_POLL|LEAVE_CHECK)\()\d+\)"), r"\1L)"),
    (re.compile(r"\b((?:SNK_(?:REQUIRE|RAISE|LEAVE_REQUIRE)|(?:snakehead|py)::tb_here|snakehead::run_main)\(.*, )\d+(\);)$"), r"\1L\2"),
    (re.compile(r"\b(SNK_WITH(?:_ASKED)?\(.*, )\d+, "), r"\1L, "),
    # names made from a place (snk_h_comp_52_11)
    (re.compile(r"_\d+_\d+(?=\b|_[a-z])"), "_L_C"),
    (re.compile(r"\bitem\d+_\d+\b"), "itemL_C"),
]


def code_lines(d: Path) -> list[str]:
    """The C++ files Snakehead wrote, one statement a line: without comments (they quote the source), and without the
    layout, as a line breaks where a number of one more digit no longer fits."""
    out = []
    for f in sorted(d.iterdir()):
        if f.suffix not in (".cppm", ".cpp", ".hpp"):
            continue
        out.append(f"== {f.name}")
        lines = [re.sub(r"\s*//.*$", "", ln).strip() for ln in f.read_text(encoding="utf-8").splitlines()]
        text = " ".join(" ".join(ln for ln in lines if ln).split())
        for statement in re.split(r"(?<=[;{}]) ", text):
            for pattern, to in NUMBERED:
                statement = pattern.sub(to, statement)
            # (neighbours of these are joined as far as they fit: one local a statement)
            m = re.fullmatch(r"(SNK_KEEP|SNK_DROP)\((.*)\);", statement)
            out += [f"{m[1]}({x});" for x in m[2].split(", ")] if m else [statement]
    return out
