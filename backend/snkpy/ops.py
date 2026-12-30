# SPDX-License-Identifier: MIT
"""The few operations of Python's that a pass has to see as what they are; all others are calls.

**An op is here only while some pass gains by it.** An int's word is twice the value, or the odd
address of an int too large for that (runtime: the VM's registers hold it so). Three modules in MIR,
and what the pass `ranges` may know of their ops. `extend` adds them to a table: the core is not changed.
"""

from __future__ import annotations

from snkbe.ir import Inst
from snkbe.parser import parse
from snkbe.ranges import fits, full, of_and, of_srem
from snkbe.table import Range, Table
from snkbe.ty import I64

TYPES = """#![mir(1)]
#![layout(ptr = 64, code = 64)]
module py;
pub type int: i64;
#[reference] pub type ref: ptr;
"""


def with_overflow(name: str, y: str) -> str:
    """`add` and its like: on two small ints, where the result is one too; else the runtime's."""
    return f"""
#[allocates, commutes]
pub op {name}(a: py::int, b: py::int) -> py::int {{
    x: i64 = reinterpret(a);
    y: i64 = reinterpret(b);
    if eq(and(or(x, y), 1), 0) {{
        r, over = {name}_ovf(x, {y});
        if over {{ br 'slow; }}
        return reinterpret::<py::int>(r);
    }}
    br 'slow;
    'slow {{ return call snk_int_{name}(a, b); }}
}}

// the same of ints that are known to be small, and their result
#[pure, commutes]
pub op {name}_small(a: py::int, b: py::int) -> py::int {{
    x: i64 = reinterpret(a);
    y: i64 = reinterpret(b);
    reinterpret::<py::int>({name}(x, {y}))
}}
""".replace(", commutes" if name == "sub" else "\0", "")


def of_bits(name: str) -> str:
    return f"""
#[allocates, commutes]
pub op {name}(a: py::int, b: py::int) -> py::int {{
    x: i64 = reinterpret(a);
    y: i64 = reinterpret(b);
    if eq(and(or(x, y), 1), 0) {{ return reinterpret::<py::int>({name}(x, y)); }}
    return call snk_int_{name}(a, b);
}}

#[pure, commutes]
pub op {name}_small(a: py::int, b: py::int) -> py::int {{
    x: i64 = reinterpret(a);
    y: i64 = reinterpret(b);
    reinterpret::<py::int>({name}(x, y))
}}
"""


def compared(name: str, inst: str) -> str:
    return f"""
#[pure]
pub op {name}(a: py::int, b: py::int) -> i8 {{
    x: i64 = reinterpret(a);
    y: i64 = reinterpret(b);
    if eq(and(or(x, y), 1), 0) {{ return {inst}(x, y); }}
    return call snk_int_{name}(a, b);
}}

#[pure]
pub op {name}_small(a: py::int, b: py::int) -> i8 {{
    {inst}(reinterpret::<i64>(a), reinterpret::<i64>(b))
}}
"""


INT = (
    """#![mir(1)]
#![layout(ptr = 64, code = 64)]
module py::int;
use py;

extern "C" {
    #[pure] fn snk_int_eq(a: py::int, b: py::int) -> i8;
    #[pure] fn snk_int_lt(a: py::int, b: py::int) -> i8;
    #[allocates] fn snk_int_add(a: py::int, b: py::int) -> py::int;
    #[allocates] fn snk_int_sub(a: py::int, b: py::int) -> py::int;
    #[allocates] fn snk_int_mul(a: py::int, b: py::int) -> py::int;
    #[allocates] fn snk_int_and(a: py::int, b: py::int) -> py::int;
    #[allocates] fn snk_int_or(a: py::int, b: py::int) -> py::int;
    #[allocates] fn snk_int_xor(a: py::int, b: py::int) -> py::int;
    #[allocates, raises] fn snk_int_mod(a: py::int, b: py::int) -> (py::int, i8);
    #[raises] fn snk_int_to_f64(a: py::int) -> (f64, i8);
}
"""
    + with_overflow("add", "y")
    + with_overflow("sub", "y")
    + with_overflow("mul", "ashr(y, 1)")
    + of_bits("and")
    + of_bits("or")
    + of_bits("xor")
    + compared("eq", "eq")
    + compared("lt", "lt_s")
    + """
// a % b with b's sign, and whether it raised
#[allocates, raises]
pub op mod(a: py::int, b: py::int) -> (py::int, i8) {
    x: i64 = reinterpret(a);
    y: i64 = reinterpret(b);
    if eq(and(or(x, y), 1), 0) {
        if gt_s(y, 0) {
            r = srem(x, y);
            return reinterpret::<py::int>(select(lt_s(r, 0), add(r, y), r)), 0;
        }
        br 'slow;
    }
    br 'slow;
    'slow {
        q, raised = call snk_int_mod(a, b);
        return q, raised;
    }
}

// the same of small ints, a not negative and b more than 0
#[pure]
pub op mod_small(a: py::int, b: py::int) -> (py::int, i8) {
    return reinterpret::<py::int>(srem(reinterpret::<i64>(a), reinterpret::<i64>(b))), 0;
}

#[raises]
pub op to_f64(a: py::int) -> (f64, i8) {
    x: i64 = reinterpret(a);
    if eq(and(x, 1), 0) { return stof::<f64>(ashr(x, 1)), 0; }
    r, raised = call snk_int_to_f64(a);
    return r, raised;
}
"""
)

LIST = """#![mir(1)]
#![layout(ptr = 64, code = 64)]
module py::list;
use py;

struct List { kind: ptr, data: ptr, size: i64, capacity: i64 }
extern "C" { #[raises] fn snk_raise_index(); }

#[reads(size)]
pub op len(xs: py::ref) -> py::int {
    p: ptr = reinterpret(xs);
    reinterpret::<py::int>(shl(load::<i64>(addr::<List>(p.size), mem: size), 1))
}

// the place that `xs[i]` means, and whether it raised
#[reads(size), raises]
pub op index(xs: py::ref, i: py::int) -> (i64, i8) {
    p: ptr = reinterpret(xs);
    n: i64 = load(addr::<List>(p.size), mem: size);
    w: i64 = reinterpret(i);
    if and(trunc::<i8>(w), 1) { br 'wrong; }
    k = ashr(w, 1);
    if lt_u(k, n) { return k, 0; }
    back = add(k, n);
    if and(lt_s(k, 0), ge_s(back, 0)) { return back, 0; }
    br 'wrong;
    'wrong {
        call snk_raise_index();
        return 0, 1;
    }
}

#[reads(size, items)]
pub op get<T: Scalar>(xs: py::ref, k: i64) -> T {
    p: ptr = reinterpret(xs);
    data: ptr = load(addr::<List>(p.data), mem: size);
    load::<T>(addr::<[T; _]>(data[k]), mem: items)
}

#[reads(size), writes(items)]
pub op set<T: Scalar>(xs: py::ref, k: i64, v: T) {
    p: ptr = reinterpret(xs);
    data: ptr = load(addr::<List>(p.data), mem: size);
    store(v, addr::<[T; _]>(data[k]), mem: items);
}
"""

# ---- what `ranges` may know of them


def small(a: list[Range]) -> bool:
    return all(x.zeros >= 1 for x in a)


def result(inst: Inst, a: list[Range]) -> Range | None:
    """The result's word, if it is no large int for certain."""
    if not small(a):
        return None
    name = inst.op.removeprefix("py::int::").removesuffix("_small")
    lo, hi = 0, -1
    if name == "add":
        lo, hi = a[0].lo + a[1].lo, a[0].hi + a[1].hi
    elif name == "sub":
        lo, hi = a[0].lo - a[1].hi, a[0].hi - a[1].lo
    elif name == "mul":
        half = Range(a[1].lo >> 1, a[1].hi >> 1)
        ends = [a[0].lo * half.lo, a[0].lo * half.hi, a[0].hi * half.lo, a[0].hi * half.hi]
        lo, hi = min(ends), max(ends)
    elif name == "and":
        r = of_and(a, I64)
        return Range(r.lo, r.hi, max(r.zeros, 1))
    elif name in ["or", "xor"]:
        if a[0].lo >= 0 and a[1].lo >= 0:
            return Range(0, (1 << max(a[0].hi, a[1].hi).bit_length()) - 1, 1)
        return Range(full(I64).lo, full(I64).hi, 1)
    return Range(lo, hi, 1) if lo <= hi and fits(lo, hi, I64) else None


def facts(inst: Inst, a: list[Range]) -> list[Range]:
    r = result(inst, a)
    return [r if r is not None else full(I64)]


def cheaper(inst: Inst, a: list[Range]) -> str:
    return inst.op + "_small" if result(inst, a) is not None else ""


def facts_mod(inst: Inst, a: list[Range]) -> list[Range]:
    if small(a) and a[1].lo > 0:
        r = of_srem(a, I64)
        top = r.hi if a[0].lo >= 0 else a[1].hi - 2
        return [Range(0, max(top, 0), 1), Range(0, 0, 8)]
    return [full(I64), Range(0, 1)]


def cheaper_mod(inst: Inst, a: list[Range]) -> str:
    return "py::int::mod_small" if small(a) and a[0].lo >= 0 and a[1].lo > 0 else ""


def facts_compare(inst: Inst, a: list[Range]) -> list[Range]:
    if small(a):
        if inst.op.startswith("py::int::lt"):
            return [Range(1, 1) if a[0].hi < a[1].lo else Range(0, 0, 8) if a[0].lo >= a[1].hi else Range(0, 1)]
        if a[0].hi < a[1].lo or a[1].hi < a[0].lo:
            return [Range(0, 0, 8)]
    return [Range(0, 1)]


def cheaper_compare(inst: Inst, a: list[Range]) -> str:
    return inst.op + "_small" if small(a) else ""


def order(inst: Inst, a: list[Range]) -> str:
    if not small(a):
        return ""
    return "slt" if inst.op.startswith("py::int::lt") else "eq"


def facts_len(inst: Inst, a: list[Range]) -> list[Range]:
    return [Range(0, 1 << 60, 1)]


def facts_index(inst: Inst, a: list[Range]) -> list[Range]:
    return [Range(0, 1 << 59), Range(0, 1)]


def extend(table: Table) -> None:
    """Adds the extension to a table: the modules, then what is known of their ops."""
    for text in [TYPES, INT, LIST]:
        parse(text, table)
    for name in ["add", "sub", "mul", "and", "or", "xor"]:
        d = table.get(f"py::int::{name}")
        d.facts, d.cheaper = facts, cheaper
        table.get(f"py::int::{name}_small").facts = facts
    for name in ["eq", "lt"]:
        d = table.get(f"py::int::{name}")
        d.facts, d.cheaper, d.order = facts_compare, cheaper_compare, order
        d = table.get(f"py::int::{name}_small")
        d.facts, d.order = facts_compare, order
    d = table.get("py::int::mod")
    d.facts, d.cheaper = facts_mod, cheaper_mod
    table.get("py::int::mod_small").facts = facts_mod
    table.get("py::list::len").facts = facts_len
    table.get("py::list::index").facts = facts_index
