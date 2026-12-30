# SPDX-License-Identifier: MIT
"""Python's operations as macros: each is a body in MIR, written once and expanded before any pass looks.

Each is written as `try_add`, which only takes small ints and says whether it could, and `add`, which goes on to
the runtime where it could not. Code that leaves where a try fails uses the first alone.

**No pass knows them**, so an op is here for its body to be shared, and not to be recognised
(docs/design/mir-step3.md has what was tried). An int's word is twice the value, or the odd address of an
int too large for that, as the VM's registers hold it. `extend` adds the modules to a table: the core is not changed.
"""

from __future__ import annotations

from snkbe.parser import parse
from snkbe.table import Table

TYPES = """#![mir(1)]
#![layout(ptr = 64, code = 64)]
module py;
pub type int: i64;
#[reference] pub type ref: ptr;
"""


def whole(name: str, result: str, effects: str) -> str:
    """The operation on any two ints: the try, and where that fails the runtime's."""
    return f"""
#[{effects}]
pub op {name}(a: py::int, b: py::int) -> {result} {{
    r, failed = py::int::try_{name}(a, b);
    if failed {{ return call snk_int_{name}(a, b); }}
    r
}}
"""


def with_overflow(name: str, y: str) -> str:
    """`add` and its like, on two small ints where the result is one too."""
    return f"""
#[pure]
pub op try_{name}(a: py::int, b: py::int) -> (py::int, i8) {{
    x: i64 = reinterpret(a);
    y: i64 = reinterpret(b);
    if ne(and(or(x, y), 1), 0) {{ return a, 1; }}
    r, over = {name}_ovf(x, {y});
    if over {{ return a, 1; }}
    return reinterpret::<py::int>(r), 0;
}}
""" + whole(name, "py::int", "allocates")


def of_bits(name: str) -> str:
    return f"""
#[pure]
pub op try_{name}(a: py::int, b: py::int) -> (py::int, i8) {{
    x: i64 = reinterpret(a);
    y: i64 = reinterpret(b);
    if ne(and(or(x, y), 1), 0) {{ return a, 1; }}
    return reinterpret::<py::int>({name}(x, y)), 0;
}}
""" + whole(name, "py::int", "allocates")


def compared(name: str, inst: str) -> str:
    return f"""
#[pure]
pub op try_{name}(a: py::int, b: py::int) -> (i8, i8) {{
    x: i64 = reinterpret(a);
    y: i64 = reinterpret(b);
    if ne(and(or(x, y), 1), 0) {{ return 0, 1; }}
    return {inst}(x, y), 0;
}}
""" + whole(name, "i8", "pure")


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
// a % b with b's sign, of small ints where b is not 0
#[pure]
pub op try_mod(a: py::int, b: py::int) -> (py::int, i8) {
    x: i64 = reinterpret(a);
    y: i64 = reinterpret(b);
    if ne(and(or(x, y), 1), 0) { return a, 1; }
    if eq(y, 0) { return a, 1; }
    r = srem(x, y);
    other = and(ne(r, 0), lt_s(xor(r, y), 0));
    return reinterpret::<py::int>(select(other, add(r, y), r)), 0;
}

// and of any two; the second result: whether it raised
#[allocates, raises]
pub op mod(a: py::int, b: py::int) -> (py::int, i8) {
    r, failed = py::int::try_mod(a, b);
    if failed {
        q, raised = call snk_int_mod(a, b);
        return q, raised;
    }
    return r, 0;
}

#[pure]
pub op try_to_f64(a: py::int) -> (f64, i8) {
    x: i64 = reinterpret(a);
    if ne(and(x, 1), 0) { return 0.0, 1; }
    return stof::<f64>(ashr(x, 1)), 0;
}

#[raises]
pub op to_f64(a: py::int) -> (f64, i8) {
    r, failed = py::int::try_to_f64(a);
    if failed {
        q, raised = call snk_int_to_f64(a);
        return q, raised;
    }
    return r, 0;
}

// whether it is an int too large for a word
#[pure]
pub op large(a: py::int) -> i8 {
    ne(and(reinterpret::<i64>(a), 1), 0)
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

// the place that `xs[i]` means, if there is one
#[reads(size)]
pub op try_index(xs: py::ref, i: py::int) -> (i64, i8) {
    p: ptr = reinterpret(xs);
    n: i64 = load(addr::<List>(p.size), mem: size);
    w: i64 = reinterpret(i);
    if ne(and(w, 1), 0) { return 0, 1; }
    k = ashr(w, 1);
    if lt_u(k, n) { return k, 0; }
    back = add(k, n);
    if and(lt_s(k, 0), ge_s(back, 0)) { return back, 0; }
    return 0, 1;
}

// the second result: whether it raised
#[reads(size), raises]
pub op index(xs: py::ref, i: py::int) -> (i64, i8) {
    k, failed = py::list::try_index(xs, i);
    if failed {
        call snk_raise_index();
        return k, 1;
    }
    return k, 0;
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


def extend(table: Table) -> None:
    """Adds the extension to a table: its modules, and nothing else."""
    for text in [TYPES, INT, LIST]:
        parse(text, table)
