# SPDX-License-Identifier: MIT
"""The command line tool, outside Snakehead's subset (files, argparse):

    python -m snkbe check FILE            verify, and print the module
    python -m snkbe run FILE F [ARG...]   call F on the interpreter
    python -m snkbe wasm FILE -o OUT      write a WebAssembly module
    python -m snkbe c FILE -o OUT         write C

`--print-after PASS` prints the module as text after a pass.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

from snkbe.cgen import write_c
from snkbe.cgen import native as c_native
from snkbe.expand import ERASE, EXPAND
from snkbe.ext import full_table
from snkbe.interp import Interpreter, scalar_text
from snkbe.ir import Module
from snkbe.layout import MirError
from snkbe.lower import lowering
from snkbe.machine import Machine, Scalar, Trap, Undefined
from snkbe.parser import parse
from snkbe.passes import run_passes
from snkbe.printer import show_module
from snkbe.table import Table
from snkbe.ty import is_float
from snkbe.verify import verify
from snkbe.wasm.module import passes, write_wasm


def run(module: Module, table: Table, name: str, words: list[str]) -> None:
    fn = module.function(name)
    if fn is None or len(words) != len(fn.params):
        raise MirError(f"no function {name} of {len(words)} parameters")
    args: list[Scalar] = []
    for i in range(len(words)):
        args.append(float(words[i]) if is_float(fn.params[i].type) else int(words[i], 0))

    def out(m: Machine, a: list[Scalar]) -> list[Scalar]:
        print(a[0])
        return []

    got = Interpreter(module, table, {"out_i64": out, "out_f64": out}).run(name, args)
    print(", ".join([scalar_text(fn.results[i], got[i]) for i in range(len(got))]))


def main() -> None:
    ap = argparse.ArgumentParser(prog="snkbe")
    ap.add_argument("command", choices=["check", "run", "wasm", "c"])
    ap.add_argument("file", type=Path)
    ap.add_argument("rest", nargs="*")
    ap.add_argument("-o", type=Path)
    ap.add_argument("--print-after")
    opts = ap.parse_args()
    table = full_table()
    try:
        module = parse(opts.file.read_text(), table)
        verify(module, table)
        if opts.print_after is not None:

            def after(name: str, m: Module) -> None:
                if name == opts.print_after:
                    print(show_module(m, table), end="")

            chosen = [EXPAND, ERASE, lowering(c_native)] if opts.command == "c" else passes()
            run_passes(module, table, chosen, True, after)
        if opts.command == "check":
            print(show_module(module, table), end="")
        elif opts.command == "run":
            run(module, table, opts.rest[0], opts.rest[1:])
        elif opts.command == "wasm":
            (opts.o or opts.file.with_suffix(".wasm")).write_bytes(write_wasm(module, table).data)
        else:
            (opts.o or opts.file.with_suffix(".c")).write_text(write_c(module, table))
    except (MirError, Undefined, Trap) as e:
        sys.exit(f"{opts.file}: {e}")


if __name__ == "__main__":
    main()
