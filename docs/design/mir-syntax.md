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
    br 'head(0, 0);

    'head(i: i64, acc: i64) {
        if ge_s(i, n) { return acc; }
        acc2, over = add_ovf(acc, i);
        if over { return call snk_int_add_big(acc, i); }    // the runtime's slow path
        br 'head(add(i, 1), acc2);
    }
}
```

**There is one kind of body.** A function has one, and so have an op, a labelled part and a branch of an `if`:

> body = instructions, one exit, and labelled bodies for use inside it

| exit | |
|---|---|
| `br 'a(x);` | to a labelled body, with its arguments |
| `return x;` | out of the function, or out of the op |
| `if c { .. } else { .. }`, `match n { 0 => { .. } _ => { .. } }` | one of several bodies. Each leaves by an exit of its own, so the `else` may be left out: what follows the `if` is then it |
| `become f(x);`, `unreachable;` | a tail call; never |

- **What a body sees** is what is written before it in the bodies around it, and their parameters: the scope of any language, and SSA's rule that a definition dominates its
  uses.
- **Labelled bodies stand at the end** of the body they belong to. They see what is before its first `if` without an `else`, not what comes after: the branch of that
  `if` may go to them too, and has not been there. One that needs a later value is written in an `else { .. }`, whose body it then belongs to.
- A label is known in the body where it is written, from its start, and in what is inside. **Only a place with several ways in needs one:** where branches meet, and a loop's head. Nothing
  flows into a labelled body without a `br`.
- The entry is the function's body, and its parameters are the function's. Nothing goes back to it.
- There is no word `block`, and no `r = block { .. }`: a value made in branches comes as the parameter of the body where they meet, or from an op.

**In memory, and in the binary form, blocks are flat.** The parser makes them so; the printer puts each block inside the one that dominates it, which every flow of control allows, a
loop with two entries too. A branch that is only a `br` is an edge and no block. So the same module comes back, and passes know nothing of nesting. When a pass changes what dominates what, the
text changes more than the module did. A block that nothing reaches has no place in this text, so the parser and every pass leave none (the verifier refuses it). **LIR whose blocks have been laid out is printed flat,** every block with its label, since there the order means something.

| | |
|---|---|
| values | `x = ...;`, `r, over = ...;`. No `let`: a value is written once, so every `=` makes a new one, and there is no assignment to tell it from |
| names | a bare name used as a value is always one of this function: a parameter or a result. A new global or a new instruction therefore never changes what a function means |
| the address of a global or a function | `&table`, `&callback` |
| a register of the CPU, in LIR | `%rax`. Before allocation it may stand beside values, one of which may be called `rax` |
| a name that is a word of the syntax | `r#match`, as in Rust. The printer writes it so by itself, and calls a value without a name `v12` |
| instructions and ops | alike, `add(a, b)`; which it is, its definition says |
| calls of functions | `call f(a, b)`, `call_ptr::<fn(i64) -> i64>(p, a)`: a call costs and does more than an instruction, and has to be seen |
| names of modules (section 5) | `sat::add`, `x64::mov_rm`, brought in by `use sat;` |
| types | `i64`, `f32x4`, `ptr`, `ptr<flash>`, `[i16; 3]`; what a language adds: `py::any`, `ref` |
| a type that nothing gives | on the result, `x: i16 = load(p);`; on a constant, `0i32`; inside another instruction, where there is no result to write it on, `load::<i16>(p)` |
| what is not a value | by its name, after the values: `load(p, align: 1)`, `any::to_int(v, state: st)`. So one sees which arguments are worked out when the program runs |
| comparisons | `lt_s`, `lt_u`, `lt_f`: signed, unsigned, floats; `eq`, `ne` |
| memory (section 4) | `static`, `const` with an address space, `struct`; an address `addr::<Node>(p.next)`, `addr::<[i16; 3]>(&t[i])` |
| properties | `#[pure]`, `#[align(16)]`; of the whole module, `#![layout(unit = 16, endian = "big")]` |
| the source's line | `r = add(a, b) @41;` |
| the end of a line | means nothing; `;` ends an instruction, so a long one may go over several lines, and after an error the parser goes on at the next `;` |

**What it is not.** There is no owning and borrowing, no inference beyond constants, and **no `a + b`**: an integer has no sign here, so an operator would have
to hide which comparison or division is meant. The words are Rust's; the meaning is the table's.

**An instruction inside another** may be written, `add(mul(a, b), c)`; the inner ones are worked out first, from the left. In memory each is an instruction, and the printer
writes one on a line, so a printed module reads back as the same module.

**Why not as an assembler writes,** `r = add.i64 a, b`? A list of such lines is easier on the eye. But an op somebody adds has to look like the ones that are there,
without a format of its own; rules need one instruction in another; and blocks and arms have to be handed over. For LIR there is a second view, to be read only:
`--asm` prints `x64::mov_rm(p, 8)` as `mov rax, [rcx + 8]`, by a line in the target's table, to be compared with what other tools print.

### What reading it costs

A JIT reads no text: it has MIR in memory or in its [binary form](mir-binary.md), and so has a compiler whose front end builds it. Text is for people, tests and files of ops,
which may be shipped in the binary form. It is to stay cheap all the same, and what makes Rust dear to parse is not taken over: there are no operators, so no
precedence; type arguments are `::<T>`, so `<` is never in doubt.

- **One token of looking ahead, no going back.** What needs more is not added.
- **Lexer and parser stay near the 690 lines** they have in `backend/`.
- **No slower than half of today's reading** (34,000 instructions a second under CPython). Step 1 of [mir.md](mir.md) measures it, and what is too dear is
  cut from the syntax.

**LIR after allocation** is written the same way, `%rax = x64::add_rr(%rax, %rcx);`. There a register is written many times, which the verifier knows from the
stage.

## 2. Ops and macros

```rust
module sat;

#[pure]
pub op add<T: Int>(a: T, b: T) -> T {
    r, over = add_ovf(a, b);
    down = lt_s(a, 0);
    limit = select(down, T::MIN, T::MAX);
    select(over, limit, r)
}

#[derive(gc::trace as trace_Node)]
struct Node { next: ref, item: ref, key: i64 }
```

The value of an op is its last expression, the one with no `;`, as in Rust, or what it returns: `return` leaves the op, never the function that uses
it. A use has no `!`: whether an op
is a macro is not its user's business.

**Only the text looks like Rust. A procedural macro is written in Python** ([mir-ops.md](mir-ops.md), section 4), and is used as any op, attribute or
derive is.

An op with a list of cases has arms, as a `match` has:

```rust
r = spec::choose(a, b, site: 12, state: st) {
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
rule add_zero:  add(x, 0) => x;
rule unbox_box: any::to_int(any::of_int(x), state: _) => x;
rule mul_pow2:  mul(x, const c) if is_pow2(c) => shl(x, log2(c));

select load_off: load::<i64>(ptradd(p, const c)) if fits_i32(c) => x64::mov_rm(p, c);
```

It reads as an arm of a `match`: a form, a condition, what it becomes. A name on the left stands for any operand, `const c` for any constant, and the
same name twice for the same value. It holds for every type the instructions allow, unless one is written, `add(x: i8, 0)`.

- **Selection stays a stage of its own** ([lir.md](lir.md)): MIR goes in and LIR comes out. A function that is half of each exists only inside a `select`
  method, and the verifier refuses it outside.
- What a CPU lacks is put into other MIR *before* selection, by the lowering there is today.
- What a rule cannot say (moving code out of a loop, leaving out an allocation) is a pass in Python, as now.

| the danger | the rule |
|---|---|
| it never ends | a `rule` makes the code cheaper by the table's costs. An equation without a direction is `rule name: a <=> b;`, and only a method that keeps all forms uses it |
| effects change their order | an instruction with an effect is neither dropped nor passed by |
| a value in the middle is used elsewhere too | it is kept. A `select` may ask `if once(x)` |
| the result hangs on the order of the rules | the order is fixed: the most specific first, then as written |
| `if` becomes a language | it names registered functions and nothing else |

**A rule is tested by the interpreter:** both sides on the same input. For `i8`, two operands are 65,536 cases, and all are run; wider types get edge values
and random ones. That finds slips; it proves nothing. Where the left side is undefined the right may do anything.

**Rules are data**, so how they are applied can be exchanged like the methods of [lir.md](lir.md): again and again, or by keeping all forms and
choosing the cheapest at the end (an e-graph).

A JIT uses few rules, sorted beforehand by the instruction they begin with.

## 4. Memory

```rust
struct Point { x: f64, y: f64 }
struct Line { from: Point, to: Point, next: ptr }    // from and to lie inside

a = slot::<Line>();
py = addr::<Line>(a.from.y);        // an address; nothing is read
y: f64 = load(py);
s = add(y, 1.0);
store(s, py);
copy(b, a, size_of::<Line>());
```

**A pointer does not say what it points at.** There is `ptr`, and one more for each address space, `ptr<flash>`. The type is written where memory is
used. A type on the pointer would promise nothing, since the `load` decides, and every other view of the same address would need an instruction that does nothing.
An output that must know, as SPIR-V, reads it from a parameter that may say so, `p: ptr of Point`; everywhere else leaving it out
changes nothing (E1 of [backend-experiment.md](backend-experiment.md)).

- Memory is touched by `load`, `store`, `copy` and its like, and calls. There is no `*p`, and `a.from.y` stands only inside `addr`. So `=` always
  names a new value.
- A pointer may be moved anywhere (`ptradd`); only an access out of bounds is undefined, and the interpreter reports it, as in the experiment.
- Between pointers and integers one goes by `ptoi` and `itop`, never silently.

**A struct is a layout and never a value.** Values of structs would need instructions to take a field out and to put one in, and every pass would have two ways to
hold the same thing. The layout is C's, or `#[packed]`. A last field may be `[i64; _]`. There is no union: the same address is read as another
struct.

- A small one travels as its fields: a function has several results, `x, y = call mid(ax, ay, bx, by);`.
- One in a `slot` is taken apart by a pass when its address goes nowhere else, so a front end may simply use slots.
- C's functions that take or return a struct by value say so in their `extern "C"` declaration, and are given addresses. Spreading it over registers is
  the target's work, not the front end's.

**`ref` is not `ptr`.** A `ref` is an object of the collector's: it is not moved, and not made an integer. The address of a field in it is taken
only after `py` is lowered to `rt`, and does not live across an instruction that may collect ([mir.md](mir.md), "Leaving"); the
verifier refuses it.

**Promises to the collector, and hints.** The difference is what happens when one is left out:

| | left out | written as |
|---|---|---|
| a promise | the program is wrong | instructions and types, which the verifier checks as far as it can: `rt::barrier`, `rt::poll`, "may collect" among the effects, `ref` |
| a hint | it is slower at most | the setting `hint:`, and nothing else is ever called so. Any collector may ignore it, and any pass may drop it |

- **No hint is defined yet.** One comes with a collector that uses it (`hint: long_lived` wants one with generations, which Snakehead's is not): until then
  nobody would notice a wrong one.
- That an object may lie on the stack, or that a barrier is not needed, is no hint: wrong, it breaks the program. **A pass proves it**, and a front end
  does not write it. A barrier is not needed for a null. For the first stores into a new object, with nothing between that may collect, it has still to be checked
  against the heap that threads share.
- `#[frozen] next: ref` in a struct says that the field is not written after the object is made, so a read may leave a loop. It is a promise.
- Whether an object holds references is seen from its struct's fields.

**Do two accesses meet?** Never guessed from the types, as C does: that breaks programs without a word. It is known in two ways:

- where the pointers come from: two slots, or two globals, are apart;
- from the front end, `load(p, mem: list_items)`. Accesses with different names are promised to be apart. The names are those of the effects (E3 of
  [mir.md](mir.md)). Without one an access may meet any other, which is slower and never wrong.

## 5. A module

```rust
module app;

use py 1;                                   // a dialect, and its version
use sat;
#![layout(ptr = 64, endian = "little")]

struct Point { x: f64, y: f64 }

const TABLE: [i16; 3] = [10, 20, 30];       // memory that is only read
static counter: i64 = 0;                    // memory that is written
static buffer: [i8; 4096];                  // zeros
#[space(flash)] const FONT: [i8; 2] = [1, 2];

extern "C" {                                // defined elsewhere
    fn snk_int_add_big(a: i64, b: i64) -> i64;
    #[pure] fn sqrt(x: f64) -> f64;
    static version: i32;
}

pub fn main() -> i32 { .. }                 // seen from outside
fn helper(x: i64) -> i64 { .. }             // not
```

- **A file is one module.** Its name stands in it, since MIR also comes from memory or a pipe, where there is no file's name. One that nobody
  uses may leave it out. Modules do not nest.
- A definition is written with its bare name and is called `sat::add` from outside, if it is `pub`.
- **`use` takes in ops, structs and rules when compiling; `extern` names a function or global that is joined when linking.** A function of another MIR module is
  `extern` too, so each module is compiled by itself. `use` has no circles, so that expansion ends.
- **The linker's name of a `pub` function or global is the name as written,** without the module's. How a language makes names is its front end's
  affair; one that is no identifier here is given by `#[symbol("Point.length")]`. Two modules with the same `pub fn` therefore clash when linked.
- The order does not matter and nothing is declared ahead of its definition.
- `static` has no `mut`: `const` is what is not written. Unlike Rust's, a `const` always lies in memory, and `&TABLE` is its address.
- An `extern` function without attributes may do anything. Forgetting one makes a program slower, not wrong; **a wrong one makes it wrong**.
- Instructions with no body in MIR (`add`, `load`, `spec::guard`) are not declared in text. Their meaning is a function in the table, in Python.

## Open

- **S1. How large the formatter's part is.** One way to print, from the start, as `rustfmt` has.
- **S2. A call of a C function with a struct by value:** how the addresses of the argument and of the place for the result are written.
- **S3. `volatile` and atomic accesses.** Named settings of `load` and `store`, `volatile: true`; their meaning beside threads is not worked out.
