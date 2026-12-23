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
from snkbe.ty import I64
from snkbe.verify import verify
from snkbe.wasm.module import write_wasm

TEXT = """
struct Pair { i64 a, f32 b }
global $pairs : [2 x Pair] = { { 5, 1.5 }, zero }
export fn $sum_to(i64 %n) -> i64 {
@entry:
    %p = addr [2 x Pair], $pairs[0].a
    %first = load i64 %p
    br @loop(0, %first)
@loop(i64 %i, i64 %acc):
    %done = icmp sge %i, %n
    brif %done, @exit(%acc), @body
@body:
    %acc2 = sat.add %acc, %i
    %i2 = add %i, 1
    br @loop(%i2, %acc2)
@exit(i64 %r):
    ret %r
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
    print(write_wasm(parse(TEXT, table), table, None, True).data.hex())
    print(write_c(parse(TEXT, table), table, None, True), end="")


main()
