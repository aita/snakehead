#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""The tables of docs/design/dict-speed.md from what run.py wrote: `python bench/dict/table.py AFTER.json... [--before
BEFORE.json...]`, in build/bench-dict/. With --slower alone what is slower than CPython or PyPy."""
import json
import sys

OPS = "get_hit get_miss read write in_hit in_miss insert copy del count keys values items".split()
KINDS = {"int": "int keys", "sstr": "short str keys", "lstr": "long str keys", "tup": "tuple keys"}
OURS, OTHERS = ("typed", "vm", "any", "vmany"), ("cpython", "pypy", "node", "cpp")
args = [a for a in sys.argv[1:] if not a.startswith("--slower")]
cut = args.index("--before") if "--before" in args else len(args)


def load(names):
    out = {}
    for name in names:
        with open(name) as f:
            out |= json.load(f)
    return out


after, before = load(args[:cut]), load(args[cut + 1:])
after = {k: v for k, v in before.items() if k.split("|")[0] in OTHERS} | after


def show(x):
    return "" if x is None else f"{x:.0f}" if x >= 100 else f"{x:.1f}"


for kind in KINDS:
    for n in (8, 1000, 1000000):
        rows = []
        for op in OPS:
            rivals = [after.get(f"{o}|{kind}|{n}|{op}") for o in ("cpython", "pypy")]
            cells, slower = [], False
            for impl in OURS:
                now, was = (d.get(f"{impl}|{kind}|{n}|{op}") for d in (after, before))
                late = now is not None and [r for r in rivals if r is not None and now > r * 1.05]
                slower = slower or bool(late)
                cell = show(now) if was is None or now is None else f"{show(was)} → {show(now)}"
                cells.append(f"**{cell}**" if late else cell)
            if slower or "--slower" not in sys.argv:
                rows.append(f"| {op} | {' | '.join(cells)} | {' | '.join(show(after.get(f'{o}|{kind}|{n}|{op}')) for o in OTHERS)} |")
        if rows:
            print(f"### {KINDS[kind]}, {n:,} entries\n\n| op | typed | VM | Any | VM, Any | CPython | PyPy | Node | C++ |\n|---|{'---:|' * 8}")
            print("\n".join(rows) + "\n")
