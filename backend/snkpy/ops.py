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
pub type any: i64;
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


def fast(name: str, y: str) -> str:
    """The same of ints that are known to be small."""
    return f"""
#[pure]
pub op fast_{name}(a: py::int, b: py::int) -> (py::int, i8) {{
    x: i64 = reinterpret(a);
    y: i64 = reinterpret(b);
    r, over = {name}_ovf(x, {y});
    return reinterpret::<py::int>(r), over;
}}
"""


def fast_compared(name: str, inst: str) -> str:
    return f"""
#[pure]
pub op fast_{name}(a: py::int, b: py::int) -> i8 {{
    {inst}(reinterpret::<i64>(a), reinterpret::<i64>(b))
}}
"""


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
    #[allocates, raises] fn snk_int_floordiv(a: py::int, b: py::int) -> (py::int, i8);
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
    + fast("add", "y")
    + fast("sub", "y")
    + fast("mul", "ashr(y, 1)")
    + fast_compared("eq", "eq")
    + fast_compared("lt", "lt_s")
    + """
// an int that an Any's word can hold: 48 bits
#[pure]
pub op try_short(a: py::int) -> (py::int, i8) {
    x: i64 = reinterpret(a);
    if ne(and(x, 1), 0) { return a, 1; }
    if ge_u(add(x, 281474976710656), 562949953421312) { return a, 1; }
    return a, 0;
}

// a % b and a // b where b is a power of two: `mask` is its word less one, `by` its place
#[pure]
pub op try_mod_mask(a: py::int, mask: i64) -> (py::int, i8) {
    x: i64 = reinterpret(a);
    if ne(and(x, 1), 0) { return a, 1; }
    return reinterpret::<py::int>(and(x, mask)), 0;
}

#[pure]
pub op try_floordiv_shift(a: py::int, by: i64) -> (py::int, i8) {
    x: i64 = reinterpret(a);
    if ne(and(x, 1), 0) { return a, 1; }
    return reinterpret::<py::int>(and(ashr(x, by), -2)), 0;
}

// ... and where it is another number above 0: `by` is its word
#[pure]
pub op try_mod_by(a: py::int, by: i64) -> (py::int, i8) {
    x: i64 = reinterpret(a);
    if ne(and(x, 1), 0) { return a, 1; }
    r = srem(x, by);
    return reinterpret::<py::int>(add(r, and(ashr(r, 63), by))), 0;
}

#[pure]
pub op try_floordiv_by(a: py::int, by: i64) -> (py::int, i8) {
    x: i64 = reinterpret(a);
    if ne(and(x, 1), 0) { return a, 1; }
    // (below 0 it is ~(~x // by): nothing here goes beyond 64 bits, whatever x is)
    low = ashr(x, 63);
    return reinterpret::<py::int>(shl(xor(sdiv(xor(x, low), by), low), 1)), 0;
}

#[pure]
pub op fast_to_f64(a: py::int) -> f64 { stof::<f64>(ashr(reinterpret::<i64>(a), 1)) }
"""
    + compared("eq", "eq")
    + compared("lt", "lt_s")
    + """
// a // b, of small ints where b is not 0
#[pure]
pub op try_floordiv(a: py::int, b: py::int) -> (py::int, i8) {
    x: i64 = reinterpret(a);
    y: i64 = reinterpret(b);
    if ne(and(or(x, y), 1), 0) { return a, 1; }
    if eq(y, 0) { return a, 1; }
    if eq(y, -2) { return a, 1; }
    q = sdiv(x, y);
    r = srem(x, y);
    other = and(ne(r, 0), lt_s(xor(r, y), 0));
    return reinterpret::<py::int>(shl(select(other, sub(q, 1), q), 1)), 0;
}

#[allocates, raises]
pub op floordiv(a: py::int, b: py::int) -> (py::int, i8) {
    r, failed = py::int::try_floordiv(a, b);
    if failed {
        q, raised = call snk_int_floordiv(a, b);
        return q, raised;
    }
    return r, 0;
}

#[pure]
pub op try_shl(a: py::int, b: py::int) -> (py::int, i8) {
    x: i64 = reinterpret(a);
    y: i64 = reinterpret(b);
    if ne(and(or(x, y), 1), 0) { return a, 1; }
    if ge_u(y, 124) { return a, 1; }
    k = ashr(y, 1);
    r = shl(x, k);
    if ne(ashr(r, k), x) { return a, 1; }
    return reinterpret::<py::int>(r), 0;
}

#[pure]
pub op try_shr(a: py::int, b: py::int) -> (py::int, i8) {
    x: i64 = reinterpret(a);
    y: i64 = reinterpret(b);
    if ne(and(or(x, y), 1), 0) { return a, 1; }
    if ge_u(y, 126) { return a, 1; }
    return reinterpret::<py::int>(and(ashr(x, ashr(y, 1)), -2)), 0;
}

// an int as a float, where that is exactly it
#[pure]
pub op try_exact(a: py::int) -> (f64, i8) {
    x: i64 = reinterpret(a);
    if ne(and(x, 1), 0) { return 0.0, 1; }
    if gt_u(add(x, 18014398509481984), 36028797018963968) { return 0.0, 1; }
    return stof::<f64>(ashr(x, 1)), 0;
}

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
    reinterpret::<py::int>(shl(load::<i64>(addr::<List>(p.size), mem: size, of: count), 1))
}

// the place that `xs[i]` means, if there is one
#[reads(size)]
pub op try_index(xs: py::ref, i: py::int) -> (i64, i8) {
    p: ptr = reinterpret(xs);
    n: i64 = load(addr::<List>(p.size), mem: size, of: count);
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

LIST += """
// whether an item more needs another place for them all
#[reads(size)]
pub op full(xs: py::ref) -> i8 {
    p: ptr = reinterpret(xs);
    ge_u(load::<i64>(addr::<List>(p.size), mem: size, of: count), load::<i64>(addr::<List>(p.capacity), mem: size, of: count))
}

// `xs.append(v)` of one that is not full
#[reads(size), writes(size, items)]
pub op append<T: Scalar>(xs: py::ref, v: T) {
    p: ptr = reinterpret(xs);
    n: i64 = load(addr::<List>(p.size), mem: size, of: count);
    data: ptr = load(addr::<List>(p.data), mem: size);
    store(v, addr::<[T; _]>(data[n]), mem: items);
    store(add(n, 1), addr::<List>(p.size), mem: size);
}
"""


ANY = """#![mir(1)]
#![layout(ptr = 64, code = 64)]
module py::any;
use py;
use py::int;

// the VM's word of an Any (runtime/vm/vm.cpp, anyw): an int of 48 bits under 0xffff, a float's bits and 2^49,
// None 0, False 6, True 7, else an object's address
extern "C" {
    #[allocates] fn snk_box_int(a: py::int) -> py::any;
    fn snk_dyn(which: i32, a: py::any, b: py::any) -> (py::any, i8);
    fn snk_to_float(a: py::any) -> (f64, i8);
    fn snk_to_int(a: py::any) -> (py::int, i8);
    fn snk_dyn_test(which: i32, a: py::any, b: py::any) -> (i8, i8);
}

#[pure]
pub op try_int(a: py::any) -> (py::int, i8) {
    w: i64 = reinterpret(a);
    if ne(lshr(w, 48), 0xffff) { return reinterpret::<py::int>(0i64), 1; }
    return reinterpret::<py::int>(ashr(shl(w, 16), 15)), 0;
}

#[pure]
pub op try_float(a: py::any) -> (f64, i8) {
    w: i64 = reinterpret(a);
    if lt_u(w, 0x2000000000000) { return 0.0, 1; }
    if ge_u(w, 0xffff000000000000) { return 0.0, 1; }
    return fbits::<f64>(sub(w, 0x2000000000000)), 0;
}

// a float, or an int as one
#[pure]
pub op try_number(a: py::any) -> (f64, i8) {
    f, no = py::any::try_float(a);
    if no {
        w: i64 = reinterpret(a);
        if ne(lshr(w, 48), 0xffff) { return 0.0, 1; }
        return stof::<f64>(ashr(shl(w, 16), 16)), 0;
    }
    return f, 0;
}

#[pure]
pub op try_ref(a: py::any) -> (py::ref, i8) {
    w: i64 = reinterpret(a);
    if ge_u(sub(w, 8), 0xfffffffffff8) { return null::<py::ref>, 1; }
    return reinterpret::<py::ref>(itop::<ptr>(w)), 0;
}

// the object, if it is one whose first word is `head`
#[reads(any)]
pub op try_object<const HEAD: i64>(a: py::any) -> (py::ref, i8) {
    w: i64 = reinterpret(a);
    if le_u(w, 7) { return null::<py::ref>, 1; }
    if ge_u(w, 0x1000000000000) { return null::<py::ref>, 1; }
    p: ptr = itop(w);
    if ne(load::<i64>(p), HEAD) { return null::<py::ref>, 1; }
    return reinterpret::<py::ref>(p), 0;
}

#[allocates]
pub op of_int(a: py::int) -> py::any {
    x: i64 = reinterpret(a);
    if eq(and(x, 1), 0) {
        if lt_u(add(x, 0x1000000000000), 0x2000000000000) {
            return reinterpret::<py::any>(or(and(ashr(x, 1), 0xffffffffffff), 0xffff000000000000));
        }
        br 'large;
    }
    br 'large;
    'large { return call snk_box_int(a); }
}

// an int that is known to have 48 bits
#[pure]
pub op of_small(a: py::int) -> py::any {
    reinterpret::<py::any>(or(and(ashr(reinterpret::<i64>(a), 1), 0xffffffffffff), 0xffff000000000000))
}

#[pure]
pub op of_float(a: f64) -> py::any {
    w = add(bitsf::<i64>(a), 0x2000000000000);
    reinterpret::<py::any>(select(eq(a, a), w, 0x7ffa000000000000))
}

#[pure]
pub op of_bool(a: i8) -> py::any {
    reinterpret::<py::any>(or(zext::<i64>(ne(a, 0)), 6))
}

#[pure]
pub op of_object(a: py::ref) -> py::any {
    reinterpret::<py::any>(ptoi::<i64>(reinterpret::<ptr>(a)))
}
""" + "".join(
    f"""
pub op {name}(a: py::any, b: py::any) -> (py::any, i8) {{
    x, no = py::any::try_int(a);
    if no {{ br 'floats; }}
    y, no2 = py::any::try_int(b);
    if no2 {{ br 'floats; }}
    r, no3 = py::int::try_{name}(x, y);
    if no3 {{ br 'other; }}
    return py::any::of_int(r), 0;
    'floats {{
        f, no4 = py::any::try_number(a);
        if no4 {{ br 'other; }}
        g, no5 = py::any::try_number(b);
        if no5 {{ br 'other; }}
        return py::any::of_float(f{name}(f, g)), 0;
    }}
    'other {{
        q, raised = call snk_dyn({number}, a, b);
        return q, raised;
    }}
}}
"""
    for number, name in enumerate(["add", "sub", "mul"])
) + "".join(
    f"""
pub op {name}(a: py::any, b: py::any) -> (i8, i8) {{
    x, no = py::any::try_int(a);
    if no {{ br 'floats; }}
    y, no2 = py::any::try_int(b);
    if no2 {{ br 'floats; }}
    return {name if number < 15 else name + "_s"}(reinterpret::<i64>(x), reinterpret::<i64>(y)), 0;
    'floats {{
        f, no4 = py::any::try_number(a);
        if no4 {{ br 'other; }}
        g, no5 = py::any::try_number(b);
        if no5 {{ br 'other; }}
        return {name if number < 15 else name + "_f"}(f, g), 0;
    }}
    'other {{
        q, raised = call snk_dyn_test({number}, a, b);
        return q, raised;
    }}
}}
"""
    for number, name in [(13, "eq"), (14, "ne"), (15, "lt"), (16, "le"), (17, "gt"), (18, "ge")]
) + """
pub op to_float(a: py::any) -> (f64, i8) {
    f, no = py::any::try_float(a);
    if no {
        q, raised = call snk_to_float(a);
        return q, raised;
    }
    return f, 0;
}

pub op to_int(a: py::any) -> (py::int, i8) {
    x, no = py::any::try_int(a);
    if no {
        q, raised = call snk_to_int(a);
        return q, raised;
    }
    return x, 0;
}
"""

FLOAT = """#![mir(1)]
#![layout(ptr = 64, code = 64)]
module py::float;
extern "C" { #[raises] fn snk_raise_zero(); }

#[pure]
pub op try_div(a: f64, b: f64) -> (f64, i8) {
    if eq(b, 0.0) { return 0.0, 1; }
    return fdiv(a, b), 0;
}

#[raises]
pub op div(a: f64, b: f64) -> (f64, i8) {
    r, failed = py::float::try_div(a, b);
    if failed {
        call snk_raise_zero();
        return 0.0, 1;
    }
    return r, 0;
}
"""


def extend(table: Table) -> None:
    """Adds the extension to a table: its modules, and nothing else."""
    for text in [TYPES, INT, LIST, ANY, FLOAT]:
        parse(text, table)
