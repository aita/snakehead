# SPDX-License-Identifier: MIT
"""Prints programs' syntax trees as the port of the parser finds them (syntax/parse.py), in the form of
compiler/ocaml/tests/trees/trees.ml, to compare with the OCaml parser's (tests/parser_port_test.py).

    print_trees.py LIST

LIST: lines of `SOURCE OUTPUT`. A source is text whose characters are the program's bytes (code points 0 to 255),
so that one that is not UTF-8 can be read too."""

from __future__ import annotations

import sys
from time import perf_counter

from base.hostio import read_text, write_text
from syntax.ast_text import write_module
from syntax.parse import parse_module
from syntax.pyast import SourceError


def main() -> None:
    # (a tree is walked as deep as the native stack holds)
    sys.setrecursionlimit(100_000)
    if len(sys.argv) != 2:
        print("usage: print_trees.py LIST")
        sys.exit(2)
    files = 0
    seconds = 0.0
    for job in read_text(sys.argv[1]).splitlines():
        path, _, to = job.partition(" ")
        src = read_text(path).encode("latin-1")
        start = perf_counter()
        try:
            body = parse_module(src)
            seconds += perf_counter() - start
            out = write_module(body)
        except SourceError as e:
            at = e.loc
            out = f"error {at.line} {at.col} {at.end_line} {at.end_col} {e.text}"
        write_text(to, out + "\n")
        files += 1
    print(f"{files} files in {seconds:.3f} s")


if __name__ == "__main__":
    main()
