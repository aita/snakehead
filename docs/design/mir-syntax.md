# The text of MIR and LIR, and rules

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (2026-12-28; that it looks like Rust is decided). Nothing here is built: `backend/` reads and writes the older text, with `%x`, `@block` and
`add.ovf`. Step 1 of [mir.md](mir.md) changes its lexer, parser, printer and the hand-written modules of its tests.

One syntax serves MIR, LIR, ops, macros' uses and rules. It is Rust's where Rust has a way to say the thing, so that most of it can be read by
who has never seen it.

## 1. A function

```rust
extern "C" { fn snk_int_add_big(a: i64, b: i64) -> i64; }

pub fn sum_to(n: i64) -> i64 {
    'entry: {
        goto 'head(0, 0)
    }
    'head(i: i64, acc: i64): {
        let done = icmp::sge(i, n);
        if done { goto 'exit(acc) } else { goto 'body }
    }
    'body: {
        let (acc2, over) = add_ovf(acc, i);
        if over { goto 'overflow } else { goto 'next }
    }
    'next: {
        let i2 = add(i, 1);
        goto 'head(i2, acc2)
    }
    'overflow: {
        let r = snk_int_add_big(acc, i);    // the runtime's slow path
        return r
    }
    'exit(r: i64): {
        return r
    }
}
```

| | |
|---|---|
| values | `let x = ...;`, `let (r, over) = ...;`. Written once: no `mut`, and no name given twice in a function |
| blocks | a label as Rust's loops have, with parameters. No falling from one into the next |
| the end of a block | `goto`, `if c { goto .. } else { goto .. }`, `match n { 0 => goto 'a, _ => goto 'b }`, `return`, `unreachable`, a tail call `become f(x)` |
| instructions, ops and functions | all are called alike, `add(a, b)`; which it is, its definition says |
| names of modules | `sat::add`, `x64::mov_rm`, brought in by `use sat;` |
| types | `i64`, `f32x4`, `ptr`, `ptr<flash>`, `[i16; 3]`; what a language adds: `py::any`, `ref` |
| a type that nothing gives | on the constant, `0i32`; else on the instruction, `load::<i16>(p)` |
| memory | `static`, `const` with an address space, `struct`; an address `addr(t[i].x)` |
| properties | `#[pure]`, `#[align(1)]`, `#[layout(unit = 16, endian = "big")]` |
| the source's line | `let r = add(a, b) @41;` |

**What it is not.** There is no owning and borrowing, no inference beyond constants, and **no `a + b`**: an integer has no sign here, so an operator would have
to hide which comparison or division is meant. The words are Rust's; the meaning is the table's.

**Calls inside calls** may be written, `add(mul(a, b), c)`, and are worked out from the left. In memory each is an instruction, and the printer
writes one on a line, so a printed module reads back as the same module.

## 2. Ops and macros

```rust
#[pure]
op sat::add<T: Int>(a: T, b: T) -> T {
    let (r, over) = add_ovf(a, b);
    let down = icmp::slt(a, 0);
    let limit = select(down, T::MIN, T::MAX);
    select(over, limit, r)
}

#[derive(gc::trace as trace_Node)]
struct Node { next: ref, item: ref, key: i64 }
```

The value of an op is its last expression, as in Rust; the `yield` that [mir-ops.md](mir-ops.md) speaks of is this. A use has no `!`: whether an op
is a macro is not its user's business.

**Only the text looks like Rust. A procedural macro is written in Python** ([mir-ops.md](mir-ops.md), section 4), and is used as any op, attribute or
derive is.

An op with a list of cases is written as a `match`:

```rust
let r = spec::choose(site(12), st) match (a, b) {
    (int, int)     => int_add,
    (float, float) => float_add,
    _              => dyn_add,
};
```

An op says in its signature that it takes arms, a block or a region. These, and the arguments, are the only forms there are: **no macro has a syntax of its own**, so
the parser reads every module without running one.

## 3. Rules

A rule says that one form may stand for another. Optimisation and the selection of instructions are written alike and are **two different
things**:

| | `rule` | `select` |
|---|---|---|
| from, to | MIR to MIR | MIR to LIR |
| lives | beside the ops it is about | in a target's file |
| knows the CPU | no | yes |
| applied | until nothing changes | each instruction covered once |

```rust
rule add_zero<T: Int>(x: T)             { add(x, 0) => x }
rule unbox_box(x: int, st: state)       { any::to_int(any::of_int(x), st) => x }
rule mul_pow2<T: Int>(x: T, c: const T) { mul(x, c) => shl(x, log2(c)) } where is_pow2(c)

select load_off(p: ptr, c: const i64)   { load::<i64>(ptradd(p, c)) => x64::mov_rm(p, c) } where fits_i32(c)
```

- **Selection stays a stage of its own** ([lir.md](lir.md)): MIR goes in and LIR comes out. A function that is half of each exists only inside a `select`
  method, and the verifier refuses it outside.
- What a CPU lacks is put into other MIR *before* selection, by the lowering there is today.
- What a rule cannot say (moving code out of a loop, leaving out an allocation) is a pass in Python, as now.

| the danger | the rule |
|---|---|
| it never ends | a `rule` makes the code cheaper by the table's costs. An equation without a direction is `rule .. { a <=> b }`, and only a method that keeps all forms uses it |
| effects change their order | an instruction with an effect is neither dropped nor passed by |
| a value in the middle is used elsewhere too | it is kept. A `select` may ask `where once(x)` |
| the result hangs on the order of the rules | the order is fixed: the most specific first, then as written |
| `where` becomes a language | it names registered functions and nothing else |

**A rule is tested by the interpreter:** both sides on the same input. For `i8`, two operands are 65,536 cases, and all are run; wider types get edge values
and random ones. That finds slips; it proves nothing. Where the left side is undefined the right may do anything.

**Rules are data**, so how they are applied can be exchanged like the methods of [lir.md](lir.md): again and again, or by keeping all forms and
choosing the cheapest at the end (an e-graph).

A JIT uses few rules, sorted beforehand by the instruction they begin with.

## Open

- **S1. Where LIR after allocation departs from this:** a register is written many times, so not by `let`. Proposed: `rax = x64::add_rr(rax, rcx);`.
- **S2. How large the formatter's part is.** One way to print, from the start, as `rustfmt` has.
