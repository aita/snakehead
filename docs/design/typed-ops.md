# Types in the bytecode, continued: classes, fields and typed instructions

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: experiment** (2026-12-30), off by default. The JIT's side (`fixed` and `strs` below) is taken in for 0.5, always on, without the options that
this page measures it by; the instruction `FIX` is made only with `SNAKEHEAD_VM_TYPED=1`. The first part, item kinds and int ranges, is
`typed-bytecode.md` on the branch `claude/05-typed-bytecode`.

**The question.** Could the VM's bytecode carry types as the JVM's and .NET's do? For typed code it mostly does already: an instruction for each type of operand, a type for each variable's register.
What is still lost between the compiler and the JIT, and what would it give to say it?

**Result**, by gain:

| | gain | needs the bytecode changed |
|---|---|---|
| **arithmetic of fixed-width ints** (`u32 * u32`, `u8(x)`), `f32(x)` | loops 1.4 to 6 times as fast in the JIT | **no**: the JIT sees it in today's bytecode. An instruction of its own gives 10% more there, and makes the **interpreter** 1.2 to 2.4 times as fast at it |
| **`==` of strs** | a loop that compares words 2.4 times as fast; the port of the VM's generator, reading its input, 2%, within the noise | no: `EQS` says the type, and the JIT did not use it |
| **classes and fields** in typed code | **nothing left to gain** | `GETF`, `SETF` and `CALLV` test nothing in compiled code |
| **the kind of a dict's keys** | **nothing** (1.00) | the test costs too little beside the search |

## 1. Where the time goes

The JIT's helpers were timed at each instruction (a patch, not kept). The largest typed program at hand is the port of the VM's generator (`compiler/python/run_vmgen.py`, some 100 modules) making its own image, 0.6 s:

| | part of the time | cycles each |
|---|---|---|
| `DSET`, `DGET` | 3.7%, 3.0% | 146, 125 |
| natives of bytes (`slice`, `decode_utf8`, `append`, ...) | 12% together | 42 to 154 |
| `EQS` | 2.8% | 50 |
| `NEWLIST` | 1.5% | 96 |

In the loops of `bench/vm_jit/narrow.py` the native `fixed.op` alone took 21%. Nothing in either list is a test of a class or of a field's type.

**Classes and fields.** The stencils of `GETF`, `SETF` and `CALLV` load, store and jump with no test: the checker has proven the class, and where a field may be `None` the bytecode says so by an instruction of its own. Dynamic code does
test, once at each instruction (its cell), but its bytecode has no types because the compiler knows none there: a note could only repeat what the cell finds.

**Dict keys.** Helpers that take the keys to be strs without asking: 1.00 of the time of a loop of `in`, `d[k]` and `d[k] = v`, so no instruction was made.

## 2. Fixed widths, two ways

Today `a * b` of two `u32` is three moves into a window, the last of them a constant that says the operation and the width, and a call of the native `fixed.op`.

- **The JIT alone** (`SNAKEHEAD_VM_JIT=fixed`): the constant is known when the code is made, so the call becomes two stencils: the operation without a test for overflow, whose low bits are right in any case, and the cut to the width.
- **An instruction**, `FIX` (`SNAKEHEAD_VM_TYPED=1` when the image is made): `R[A] = R[B] op R[C]`, the operation and the width in a word. The same stencils, and no moves.

`+ - * & | ^` and the conversion, of 8, 16 and 32 bits; the rest (`//`, `%`, shifts, 64 bits) stays the native's. `f32(x)` is a stencil in both.

`bench/vm_jit/fixed.py --scale 4`, the fastest of 15 runs, as a part of today's JIT's time (the same engine twice differs by up to 5%):

| | today, ms | the JIT alone | the instruction, by a helper | the instruction | with strs too |
|---|---|---|---|---|---|
| fnv: `^` and `*` of `u32` | 19.2 | 0.17 | 0.70 | 0.12 | 0.12 |
| xorshift: `^`, `+`, and shifts by the native | 17.7 | 0.43 | 0.82 | 0.40 | 0.41 |
| blur: `u8(x)` | 7.2 | 0.62 | 1.00 | 0.58 | 0.58 |
| dot: `*` and `+` of `i32` | 8.7 | 0.30 | 0.87 | 0.26 | 0.25 |
| mix: `f32(x)` | 3.4 | 0.71 | 1.00 | 0.71 | 0.68 |
| kinds: words compared | 7.4 | 1.04 | 1.03 | 1.01 | 0.42 |

**The interpreter** (`--scale 1`, of 9 runs) with the instruction: fnv 0.42, xorshift and dot 0.65, blur 0.85, the others 1.00. This is where boards would gain, which have no JIT; no board was measured.

**strs** (`SNAKEHEAD_VM_JIT=strs`): one object, another length, another hash where both are known, else up to 32 bytes of text; a longer one is the helper's.

## 3. What it costs

| | |
|---|---|
| the VM's text | 5 KB for all of it, the helper and the 24 stencils |
| lines | the JIT 55, the stencils 57; the instruction 12 more in `vmgen.ml`, 6 in the check of images, 1 in the interpreter |
| images | smaller with the instruction: `fixed.py` 7,432 to 7,220 bytes |
| the Python port | the number of the instruction is in its table. It does not write it: `fixed_call` would, some 8 lines |

## 4. Is it right?

| what | result |
|---|---|
| `tests/vm_typed_ops_test.py`: random arithmetic of six widths with operands past 64 bits, `f32()` at its ends, strs of 0 to 70 characters, in 10 ways against CPython | 120 of 120 programs the same |
| `tests/vm_test.py` and its REPL, all of it on and compiled at the first call | OK |
| `tests/vm_jit_test.py`, all of it off | OK |

Not tested: AddressSanitizer, the stress collector, other processors.

## 5. What this says (**[Proposed]**)

1. **No move to a bytecode like the JVM's.** For typed code the types are there, but for the two places found so far: the kind of a fixed-width list, and arithmetic of fixed widths.
2. **Take the JIT's side of the fixed widths and `EQS`**: most of the gain, with no change of an image.
3. **`FIX` as an instruction** is worth it if fixed widths matter on boards, or in the interpreter. Otherwise not.
4. **What typed programs wait for is elsewhere**: dicts, natives of bytes, making lists.
