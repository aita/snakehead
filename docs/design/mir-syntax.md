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
        done = icmp::sge(i, n);
        if done { goto 'exit(acc) } else { goto 'body }
    }
    'body: {
        acc2, over = add_ovf(acc, i);
        if over { goto 'overflow } else { goto 'next }
    }
    'next: {
        i2 = add(i, 1);
        goto 'head(i2, acc2)
    }
    'overflow: {
        big = call snk_int_add_big(acc, i);    // the runtime's slow path
        return big
    }
    'exit(r: i64): {
        return r
    }
}
```

| | |
|---|---|
| values | `x = ...;`, `r, over = ...;`. No `let`: a value is written once, so every `=` makes a new one, and there is no assignment to tell it from |
| blocks | a label as Rust's loops have, with parameters. No falling from one into the next |
| the end of a block | `goto`, `if c { goto .. } else { goto .. }`, `match n { 0 => goto 'a, _ => goto 'b }`, `return`, `unreachable`, a tail call `become f(x)` |
| instructions and ops | alike, `add(a, b)`; which it is, its definition says |
| calls of functions | `call f(a, b)`, `call_ptr::<fn(i64) -> i64>(p, a)`: a call costs and does more than an instruction, and has to be seen |
| names of modules | `sat::add`, `x64::mov_rm`, brought in by `use sat;` |
| types | `i64`, `f32x4`, `ptr`, `ptr<flash>`, `[i16; 3]`; what a language adds: `py::any`, `ref` |
| a type that nothing gives | on the constant, `0i32`; else on the instruction, `load::<i16>(p)` |
| memory | `static`, `const` with an address space, `struct`; an address `addr(t[i].x)` |
| properties | `#[pure]`, `#[align(1)]`, `#[layout(unit = 16, endian = "big")]` |
| the source's line | `r = add(a, b) @41;` |
| the end of a line | means nothing; `;` ends an instruction, so a long one may go over several lines, and after an error the parser goes on at the next `;` |

**What it is not.** There is no owning and borrowing, no inference beyond constants, and **no `a + b`**: an integer has no sign here, so an operator would have
to hide which comparison or division is meant. The words are Rust's; the meaning is the table's.

**An instruction inside another** may be written, `add(mul(a, b), c)`, and are worked out from the left. In memory each is an instruction, and the printer
writes one on a line, so a printed module reads back as the same module.

**Why not as an assembler writes,** `r = add.i64 a, b`? A list of such lines is easier on the eye. But an op somebody adds has to look like the ones that are there,
without a format of its own; rules need one instruction in another; and blocks and arms have to be handed over. For LIR there is a second view, to be read only:
`--asm` prints `x64::mov_rm(p, 8)` as `mov rax, [rcx + 8]`, by a line in the target's table, to be compared with what other tools print.

### What reading it costs

A JIT reads no text: it has MIR in memory or in its binary form, and so has a compiler whose front end builds it. Text is for people, tests and files of ops,
which may be shipped in the binary form. It is to stay cheap all the same, and what makes Rust dear to parse is not taken over: there are no operators, so no
precedence; type arguments are `::<T>`, so `<` is never in doubt.

- **One token of looking ahead, no going back.** What needs more is not added.
- **Lexer and parser stay near the 690 lines** they have in `backend/`.
- **No slower than half of today's reading** (34,000 instructions a second under CPython). Step 1 of [mir.md](mir.md) measures it, and what is too dear is
  cut from the syntax.

**LIR after allocation** is written the same way, `rax = x64::add_rr(rax, rcx);`. There a register is written many times, which the verifier knows from the
stage.

## 2. Ops and macros

```rust
#[pure]
op sat::add<T: Int>(a: T, b: T) -> T {
    r, over = add_ovf(a, b);
    down = icmp::slt(a, 0);
    limit = select(down, T::MIN, T::MAX);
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
r = spec::choose(site(12), st) match (a, b) {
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

- **S1. How large the formatter's part is.** One way to print, from the start, as `rustfmt` has.
