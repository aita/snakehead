# SPDX-License-Identifier: MIT
"""Ops and types defined in MIR: what the package may not mix up, and what it has to refuse.

- a program gives the same whether its ops are run as calls, expanded, erased or worked out too;
- neither the names of a body nor those of its user change what the other means;
- a constant, a struct or a function of an op's module comes along, under a name that is free;
- a wrong definition or a wrong use is refused where it is written, with the words given here.

    python tests/ops_test.py
"""

from __future__ import annotations

import math
from concurrent.futures import ProcessPoolExecutor

import harness  # which puts the package on the path
from gen import random_module
from harness import Call, full_table, interpret
from snkbe.expand import ERASE, EXPAND
from snkbe.ext import full_table as samples
from snkbe.layout import MirError
from snkbe.parser import parse
from snkbe.params import PARAMS
from snkbe.passes import run_passes
from snkbe.printer import show_module
from snkbe.ranges import RANGES
from snkbe.simplify import SIMPLIFY
from snkbe.table import Table
from snkbe.thread import THREAD
from snkbe.verify import verify

# the user has every name the bodies of ops.mir have, for other things
CLASH = """
use demo;
extern "C" { fn out_i64(p0: i64); }
struct Pair { a: i8, b: i8 }
struct demo_Pair { a: i16 }
static weights: [i32; 4] = [1, 1, 1, 1];
fn half(n: i64) -> i64 { return add(n, 1000); }
fn slow(n: i64) -> i64 { return n; }
pub fn main(n: i64) -> (i64, i64, i64, i64) {
    x = add(n, 1);
    y = add(n, 2);
    q = add(n, 3);
    cell = slot::<Pair>();
    store(7i8, addr::<Pair>(cell.b));
    p = addr::<[i32; 4]>(&weights[1i32]);
    i: i64 = sext(load::<i32>(p));
    br 'loop(x, 0);
    'loop(r: i64, sum: i64) {
        q1, b = demo::divmod(q, y);
        a = demo::gcd(demo::gcd(b, x), demo::gcd(y, 12));
        over = demo::through(r);
        low = demo::weigh(3);
        s = demo::show(demo::add(demo::of_int(over), demo::of_int(low)));
        t = demo::show(demo::add(reinterpret::<demo::any>(3i64), demo::of_int(1)));
        sum2 = add(sum, add(add(a, s), add(q1, t)));
        if gt_s(sum2, 500) { br 'out; }
        br 'loop(add(r, 1), sum2);
        'out { return sum2, call half(i), call slow(over), demo::round_up::<16>(y); }
    }
}
"""

WRONG = [
    ("module m; pub op f(a: i32) -> i32 { add(a, 1i64) }", "in m::f"),
    ("module m; pub op f<T: Int>(a: T) -> i64 { sext(a) }", "in m::f"),
    ("module m; pub op f<T: Int>(a: T) -> T { m::f(a) }", "no instruction 'm::f'"),
    ("module m; #[pure] pub op f(p: ptr) -> i32 { load::<i32>(p) }", "its body may do 'reads(any)'"),
    ("module m; #[reads(items)] pub op f(p: ptr) -> i32 { load::<i32>(p, mem: other) }", "reads(other)"),
    ("module m; #[pure] pub op f(p: ptr) { trap; }", "raises"),
    ("pub op f() { return; }", "has a name"),
    ("module m; pub op f() { return; } pub op f() { return; }", "defined twice"),
    ("module sat; pub op add(a: i32) -> i32 { a }", "defined twice"),
    ("fn f(a: i32) -> i32 { return sat::add(a, 1); }", "write `use sat;`"),
    ("use none;", "no module 'none'"),
    ("use sat; fn f(a: f64) -> f64 { return sat::add(a, a); }", "T has to be an integer"),
    ("use sat; fn f(a: i32, b: i64) -> i32 { return sat::add(a, b); }", "operand 2 is i64"),
    ("use sat; fn f() -> i32 { return sat::add(1, 2); }", "write what T is"),
    ("use demo; fn f(a: demo::any) -> demo::any { return add(a, a); }", "has to be an integer"),
    ("use demo; fn f(a: demo::any) -> i64 { return a; }", "result 1 is demo::any"),
    ("use demo; fn f(a: demo::any) -> i32 { return reinterpret::<i32>(a); }", "not made of the same"),
    ("module m; #[reference] pub type t: i64;", "cannot be made of"),
    ("module m; #[reference] pub type t: ptr; fn f(p: m::t) -> i32 { return load::<i32>(p); }", "an operand is m::t"),
    ("fn f(p: ptr) -> i32 { return load::<i32>(p, color: red); }", "no setting 'color'"),
]

PRIVATE = """
module counter;
static count: i32;
pub op next() -> i32 {
    n = add(load::<i32>(&count), 1);
    store(n, &count);
    n
}
"""


def clash(n: int) -> str:
    """What CLASH's main gives, worked out here."""

    def unsigned(v: int) -> int:
        return v % (1 << 64)

    x, y, q = n + 1, n + 2, n + 3
    q1, b = divmod(unsigned(q), unsigned(y)) if y else (0, q)
    q1 = q1 if q1 < 1 << 63 else q1 - (1 << 64)
    a = math.gcd(math.gcd(unsigned(b), unsigned(x)), math.gcd(unsigned(y), 12))
    r, total = x, 0
    while True:
        total += a + (r + 6 + 8 * -5) + q1 + (((3 ^ 2) | 1) >> 1)
        if total > 500:
            return f"main = {total}, {1 + 1000}, {r}, {(y + 15) & -16}"
        r += 1


FOLDED = """
use sat;
use demo;
pub fn main(n: i8) -> (i8, i64, i64, i64) {
    a = sat::add::<i8>(100, 100);
    s = demo::show(demo::add(demo::of_int(4), demo::of_int(5)));
    x = add(n, 1);
    return a, s, demo::round_up::<8>(17), demo::weigh(3);
}
"""


def check_folded(table: Table) -> None:
    """Of an op on constants nothing is left but what calls or reads memory."""
    module = parse(FOLDED, table)
    run_passes(module, table, [EXPAND, ERASE, SIMPLIFY], True)
    main = module.function("main")
    assert main is not None
    ops = [i.op for b in main.blocks for i in b.insts]
    if any(op in ops for op in ["add_ovf", "brif", "select", "icmp", "and", "shl"]):
        raise SystemExit(f"not worked out: {show_module(module, table)}")


def ways(text: str, table: Table, calls: list[Call]) -> list[str]:
    """What the calls do, which has to be the same before and after each pass."""
    module = parse(text, table)
    want = interpret(module, table, calls)
    for passes in [[EXPAND], [EXPAND, ERASE], [EXPAND, ERASE, SIMPLIFY], [EXPAND, ERASE, THREAD, PARAMS, SIMPLIFY, RANGES, SIMPLIFY]]:
        module = parse(text, table)
        run_passes(module, table, passes, True)
        if any("::" in i.op for f in module.functions for b in f.blocks for i in b.insts):
            raise SystemExit("an op is left")
        have = interpret(module, table, calls)
        if have != want:
            raise SystemExit(f"{passes[-1].name}: {have[-3:]}, not {want[-3:]}")
    return want


def random_ones(first: int) -> None:
    table = full_table()
    for seed in range(first, first + 5):
        text = show_module(random_module(seed, 32), table)
        ways(text, table, [Call("main", [3, 1.5])])


def refused(text: str, table: Table, words: str) -> None:
    try:
        verify(parse(text, table), table)
    except MirError as e:
        if words not in str(e):
            raise SystemExit(f"{text}\nis refused with: {e}\nnot: {words}") from None
        return
    raise SystemExit(f"{text}\nis accepted; not: {words}")


def main() -> None:
    table = full_table()
    numbers = [0, 5, 100, -7]
    got = ways(CLASH, table, [Call("main", [n]) for n in numbers])
    lines = [x for x in got if x.startswith("main")]
    if lines != [clash(n) for n in numbers]:
        raise SystemExit(f"names that clash: {lines}, not {[clash(n) for n in numbers]}")
    with ProcessPoolExecutor(4) as pool:
        for _ in pool.map(random_ones, range(200, 260, 5)):
            pass
    check_folded(table)
    for text, words in WRONG:
        refused(text, full_table(), words)
    # its state would be another in each module that uses the op
    parse(PRIVATE, table)
    user = parse("use counter; pub fn f() -> i32 { return counter::next(); }", table)
    try:
        run_passes(user, table, [EXPAND])
    except MirError as e:
        if "export it" not in str(e):
            raise
    else:
        raise SystemExit("a private static of another module is used")
    # the same module read twice is one; the samples need nothing of the tests
    parse(PRIVATE, table)
    samples()
    print(f"ops: 61 programs run as calls and after each pass, {len(WRONG) + 1} refused as they should be")


if __name__ == "__main__":
    main()
