# SPDX-License-Identifier: MIT
"""The whole library in one program of Snakehead's subset, to check it (or compile it) with
Snakehead's own compiler: `snakehead check tests/subset_main.py`, with `snkbe/` beside the file.

It reads a module, verifies it, prints it, runs it, and writes it as WebAssembly and as C.
"""

from __future__ import annotations

from snkbe.cgen import write_c
from snkbe.ext import full_table
from snkbe.interp import Host, Interpreter, scalar_text
from snkbe.machine import Scalar
from snkbe.parser import parse
from snkbe.printer import show_module
from snkbe.passes import run_passes
from snkbe.simplify import SIMPLIFY
from snkbe.expand import ERASE, EXPAND
from snkbe.ty import I64
from snkbe.verify import verify
from snkbe.wasm.module import write_wasm

TEXT = """
use sat;
struct Pair { a: i64, b: f32 }
static pairs: [Pair; 2] = [{ a: 5, b: 1.5 }, zero];
pub fn sum_to(n: i64) -> i64 {
    first: i64 = load(addr::<[Pair; 2]>(&pairs[0].a));
    br 'loop(0, first);
    'loop(i: i64, acc: i64) {
        if ge_s(i, n) { return acc; }
        br 'loop(add(i, 1), sat::add(acc, i));
    }
}
"""


def main() -> None:
    table = full_table()
    module = parse(TEXT, table)
    verify(module, table)
    print(show_module(module, table), end="")
    hosts: dict[str, Host] = {}
    args: list[Scalar] = [10]
    for v in Interpreter(module, table, hosts).run("sum_to", args):
        print(scalar_text(I64, v))
    run_passes(module, table, [EXPAND, ERASE, SIMPLIFY], True)
    print(show_module(module, table), end="")
    print(write_wasm(parse(TEXT, table), table, None, True).data.hex())
    print(write_c(parse(TEXT, table), table, None, True), end="")


main()
