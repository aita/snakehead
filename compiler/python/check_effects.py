# SPDX-License-Identifier: MIT
"""Runs the port of the effects pass (effects.py) over programs' HIR and compares what it finds
with what the OCaml pass found, which `snakehead emit hir` writes with it: docs/design/self-hosting.md.

    check_effects.py [--repeat N] LIST

LIST is a file of paths of JSON documents, one a line. Each function and method whose raise set
(its classes in their order) or fail flag differs is a line; the last line has the counts and the
seconds spent reading and in the pass (the fastest of N)."""

from __future__ import annotations

import sys
from time import perf_counter

from base.hostio import read_text
from base.json_value import parse
from hir.hir import Cls
from hir.hir_json import Found, read_document
from semantic.effects import Effects


def names(cs: list[Cls]) -> str:
    return " ".join([c.name for c in cs])


def differs(path: str, what: str, want: Found, raises: list[Cls], fails: bool, classes: list[Cls]) -> int:
    if [c.index for c in raises] == want.raises and fails == want.fails:
        return 0
    print(f"{path}: {what}: raises [{names(raises)}] fails {fails}, OCaml: [{names([classes[i] for i in want.raises])}] {want.fails}")
    return 1


def main() -> None:
    # (the passes walk trees: as deep as the native stack holds)
    sys.setrecursionlimit(100_000)
    args = sys.argv[1:]
    repeat = 1
    if len(args) == 3 and args[0] == "--repeat":
        repeat = int(args[1])
        args = args[2:]
    if len(args) != 1:
        print("usage: check_effects.py [--repeat N] LIST")
        sys.exit(2)
    reading = 0.0
    running = 0.0
    programs = 0
    checked = 0
    wrong = 0
    for path in read_text(args[0]).splitlines():
        text = read_text(path)
        start = perf_counter()
        doc = parse(text)
        d = read_document(doc)
        parsed = perf_counter() - start
        start = perf_counter()
        found = Effects(d.program)
        found.run()
        best = perf_counter() - start
        for _ in range(repeat - 1):
            d = read_document(doc)
            start = perf_counter()
            found = Effects(d.program)
            found.run()
            best = min(best, perf_counter() - start)
        reading += parsed
        running += best
        programs += 1
        p = d.program
        done: dict[int, bool] = {}
        for m in p.modules:
            for f in m.funcs + m.closures + m.method_closures:
                if f.index not in done:
                    done[f.index] = True
                    checked += 1
                    wrong += differs(path, f"{m.name}.{f.name}:{f.line}", d.functions[f.index], found.written(f.raises), f.fails, p.classes)
            for c in m.classes:
                for me in c.methods:
                    checked += 1
                    wrong += differs(path, f"{m.name}.{c.name}.{me.name}", d.methods[me.index], found.written(me.raises), me.fails, p.classes)
    print(f"{programs} programs, {checked} functions and methods, {wrong} differ; read {reading:.3f} s, pass {running:.3f} s")
    if wrong > 0:
        sys.exit(1)


if __name__ == "__main__":
    main()
