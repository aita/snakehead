# SPDX-License-Identifier: MIT
"""Runs the port of the passes over the syntax tree on programs' trees, and prints what each gives in the form of
compiler/ocaml/tests/syntax_passes/passes.ml, to compare with the OCaml's (tests/syntax_passes_test.py).

    print_passes.py LIST

LIST: lines of `TREE OUTPUT`; the tree is the one passes.ml wrote (ast_text.py), after a line that says whether the
program is `dynamic` code or `static`. A pass that finds an error leaves the
tree as it was for the next."""

from __future__ import annotations

import sys
from time import perf_counter

from base.hostio import read_text, write_text
from syntax import cpython_warnings, ctxmgr, decorate, dynamic, mangle, own_member, suspend, threads, walrus
from syntax.ast_text import read_module, write_module
from syntax.ast_walk import blocks, contains_yield, yield_in_cleanup
from syntax.pyast import ClassDef, FunctionDef, SourceError, Stmt

PASSES = ["cpython_warnings", "walrus", "suspend", "ctxmgr", "threads", "decorate", "mangle", "own_member", "dynamic"]
# the names that own_member takes for ones a program and our standard library both have
OWN = ["_index", "_next", "_state", "x", "name", "n", "items"]


def run(name: str, body: list[Stmt], facts: ctxmgr.Facts, is_dynamic: bool) -> list[Stmt]:
    match name:
        case "cpython_warnings":
            cpython_warnings.check(body)
        case "walrus":
            walrus.check(body)
        case "suspend":
            return suspend.module(body)
        case "ctxmgr":
            return ctxmgr.module(body, facts)
        case "threads":
            return threads.module(body)
        case "decorate":
            return decorate.module(body, facts, "prog.py", is_dynamic)
        case "mangle":
            return mangle.module(body)
        case "own_member":
            return own_member.module(body, OWN)
        case "dynamic":
            return dynamic.module(body, [])  # (of every program, as if it said it is dynamic code)
        case _:
            raise ValueError(name)
    return body


def show_facts(facts: ctxmgr.Facts) -> list[str]:
    out = [f"generated {l.line} {l.col} {l.end_line} {l.end_col}\n" for l in facts.generated]
    out += [f"passes_on {l.line} {l.col} {l.end_line} {l.end_col}\n" for l in facts.passes_on]
    out += [f"source_name {made} {line} {name}\n" for (made, line), name in facts.source_names.items()]
    out += [f"left_out {name}\n" for name in facts.left_out]
    return sorted(out)


def yields(body: list[Stmt], out: list[str]) -> None:
    """What each function's body yields: anything, and in what dropping the generator leaves to run."""
    for s in body:
        match s.s:
            case FunctionDef() as f:
                says = f"{str(contains_yield(f.body)).lower()} {str(yield_in_cleanup(f.body)).lower()}"
                out.append(f"yields {f.name} {s.loc.line} {says}\n")
                yields(f.body, out)
            case ClassDef() as c:
                yields(c.body, out)
            case _:
                for b in blocks(s):
                    yields(b, out)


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
        kind, _, tree = read_text(path).partition("\n")
        body = read_module(tree)
        facts = ctxmgr.Facts()
        out: list[str] = []
        for name in PASSES:
            start = perf_counter()
            try:
                after = run(name, body, facts, kind == "dynamic")
                seconds[name] += perf_counter() - start
                if name != "cpython_warnings" and name != "walrus":
                    body = after
                    out.append(f"== {name} {write_module(body)}\n")
                if name == "ctxmgr" or name == "decorate":
                    out.extend(show_facts(facts))
            except SourceError as e:
                at = e.loc
                out.append(f"== {name} error {at.line} {at.col} {at.end_line} {at.end_col} {own_member.written(e.text)}\n")
        yields(body, out)
        write_text(to, "".join(out))
        programs += 1
    print(f"{programs} programs; " + ", ".join(f"{name} {s:.3f} s" for name, s in seconds.items()))


if __name__ == "__main__":
    main()
