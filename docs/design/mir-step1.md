# MIR, step 1: ops and types defined in MIR

A report on step 1 of the order of work in `mir.md` (a draft that is not in this tree yet, as are `mir-ops.md` and `mir-syntax.md`).
The code is `backend/`, an experiment that nothing in the compiler uses. **Its condition is met**: `sat::add` and `gc::shade` are ops with a
body, and a type and ops are added with no edit to the core or a pass. `backend/tests/ops.mir` is the evidence, a module that only the tests know.

## 1. What there is

```rust
module demo;
pub type any: i64;                                   // a language's type, and what it is made of

#[pure]
pub op gcd<T: Int>(a: T, b: T) -> T {
    br 'head(a, b);
    'head(x: T, y: T) {
        if eq(y, 0) { return x; }
        br 'head(y, urem(x, y));
    }
}
```

| | in `backend/snkbe` |
|---|---|
| text | the Rust-like syntax, read and printed (`lexer.py`, `parser.py`, `printer.py`); the old one is gone |
| E1, types | `pub type`, also `#[reference]`; `reinterpret` goes to and from what it is made of; the pass `erase` drops them |
| E2, immediates | an op's `<const N: i64>`, and settings an entry declares (`mem: items`) |
| E3, effects | a set: reads and writes of named memory, allocates, collects, raises, runs. Found from an op's body, or written and then checked against it |
| E4, expansion | the pass `expand` puts an op's body in the place of its use, whatever its flow graph is |
| E5, what passes ask | `simplify.py` works out constants with an entry's own meaning, the interpreter's, so it lists no instruction. Facts are not there |

An op's body is checked where it is defined, once for each type of its class. The interpreter runs an op as a call of its body.
What a body uses of its module comes along: a private function or constant as a copy with a name of its own, an exported one as an import.

## 2. What was tested

- the hand-written modules, on the interpreter, as WebAssembly and as C (clang, and gcc with its sanitizers);
- every operation without effects, ops among them, on each type and on edge values;
- random programs, which now use the ops and the type of `ops.mir`, on the interpreter and both back ends;
- the same with the ops never expanded, expanded, erased, and simplified: the same output each time;
- a program that has the bodies' names for other things, against a model of it in Python;
- 21 wrong definitions and uses, each refused with the words it should be.

Snakehead compiles the library, and the compiled one prints what CPython's does for `tests/subset_main.py`.

The parser reads about two thirds as many instructions a second as the old one (42,000 against 62,000 under CPython 3.14, the best of five
runs of each on a noisy machine, on random programs), since the text has more words. Half of the old speed was the limit set.

## 3. Decided on the way, to be confirmed

- **A bare name is always the core's.** A module writes its own op's name in full, `sat::add`, also inside itself.
- **An op is defined before the ops that use it**, so none can use itself, and expansion ends.
- **An op of another module may not use a private `static`** that is not `const`: each user would have a copy. It has to be exported.
- **A block that nothing reaches is refused.** Nested text has no place for one.
- **A block that is only a `br`** has a label, since `{ br 'x; }` behind an `if` is an edge and no block.
- **`trap` counts as `raises`**, so that an op that may stop the program is not moved or dropped.
- `reinterpret`, `pub type` and `#[reference]` are names chosen here.

## 4. Not done

- **Macros in Python**, and `spec::choose` and `spec::cached` with them. Their optimised forms need the states and guards of step 4;
  their form ahead of time could be made before.
- Blocks and states as operands of an op, regions, attributes and derives (so `gc::trace` too).
- Facts (the other half of E5), and a use of `mem: items`: it is kept, printed and part of an op's effects, but no pass asks.
- Numbers in memory instead of names (O2 of `mir.md`).
- An error in a body names the op and the line, not the place of the use.
- `T: Ptr` is checked with `ptr` alone, not with other address spaces (P3 of `mir-ops.md`).
