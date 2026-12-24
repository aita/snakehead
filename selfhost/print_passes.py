# SPDX-License-Identifier: MIT
"""Runs the port of the passes over the syntax tree on programs' trees, and prints what each gives in the form of
compiler/tests/syntax_passes/passes.ml, to compare with the OCaml's (tests/syntax_passes_test.py).

    print_passes.py LIST

LIST: lines of `TREE OUTPUT`; the tree is the one passes.ml wrote (ast_text.py). A pass that finds an error leaves the
tree as it was for the next."""

from __future__ import annotations

import sys
from time import perf_counter

import cpython_warnings
import mangle
import suspend
import walrus
from ast_text import read_module, write_module
from hostio import read_text, write_text
from pyast import SourceError, Stmt

PASSES = ["cpython_warnings", "walrus", "suspend", "mangle"]


def run(name: str, body: list[Stmt]) -> list[Stmt]:
    match name:
        case "cpython_warnings":
            cpython_warnings.check(body)
        case "walrus":
            walrus.check(body)
        case "suspend":
            return suspend.module(body)
        case "mangle":
            return mangle.module(body)
        case _:
            raise ValueError(name)
    return body


def main() -> None:
    # (the passes walk trees: as deep as the native stack holds)
    sys.setrecursionlimit(100_000)
    if len(sys.argv) != 2:
        print("usage: print_passes.py LIST")
        sys.exit(2)
    programs = 0
    seconds = {name: 0.0 for name in PASSES}
    for job in read_text(sys.argv[1]).splitlines():
        path, _, to = job.partition(" ")
        body = read_module(read_text(path))
        out: list[str] = []
        for name in PASSES:
            start = perf_counter()
            try:
                after = run(name, body)
                seconds[name] += perf_counter() - start
                if name == "suspend" or name == "mangle":
                    body = after
                    out.append(f"== {name} {write_module(body)}\n")
            except SourceError as e:
                at = e.loc
                out.append(f"== {name} error {at.line} {at.col} {at.end_line} {at.end_col} {e.text}\n")
        write_text(to, "".join(out))
        programs += 1
    print(f"{programs} programs; " + ", ".join(f"{name} {s:.3f} s" for name, s in seconds.items()))


if __name__ == "__main__":
    main()
