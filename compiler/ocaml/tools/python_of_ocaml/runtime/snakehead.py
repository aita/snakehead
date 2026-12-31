# SPDX-License-Identifier: MIT
"""The compiler, translated from its OCaml (compiler/ocaml/tools/python_of_ocaml): what `snakehead` runs.

Its functions call themselves as deep as the OCaml's, which has a gigabyte of stack: run it with a large one (ulimit -s)."""

from __future__ import annotations

import sys

import ocaml_rt
from cli import command

if __name__ == "__main__":
    sys.setrecursionlimit(1_000_000)
    code = 0
    try:
        command.run_command()
    except SystemExit as e:
        # (a variable of its own: a test says nothing of a field)
        given = e.code
        code = given if isinstance(given, int) else 1
    ocaml_rt.run_at_exit()
    ocaml_rt.flush_std()
    sys.exit(code)
