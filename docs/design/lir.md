# LIR, and a back end that is easy to experiment with

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (2026-12-28). Nothing here is built. SPEC.md section 10 has the order: MIR and LIR come after 0.4, with what needs
them. [mir.md](mir.md) is the level above; [backend-experiment.md](backend-experiment.md) is what exists of MIR.

**The aim:** for a programmer who wants to experiment with back ends, MIR and LIR are easier to work with than LLVM or GCC. Two
experiments count alike:

- **a new CPU**, or another form of output;
- **a new method**: of selecting instructions, allocating registers, ordering instructions.

## In short

- **LIR is MIR's data structure and text with a target's table of instructions.** Nothing new to learn below MIR.
- **What a CPU is and how code is made for it are apart.** A target is a table; a method is a function that asks
  the table. Any method works with any target.
- **Every stage can be run, printed, read back and checked.** One can begin at any of them with a file written by hand.
- **A target that is not finished works**: what it lacks is lowered to calls.
- **An abstract CPU with settings** makes hard cases for a method without a machine.

## 1. What "easier" means

| | how it is held to |
|---|---|
| **B1** Little to read | one table says what an instruction means. A back end's author never meets `py` or `spec`: they are lowered before |
| **B2** Begin and stop anywhere | each stage reads and writes text |
| **B3** Half of it already works | an instruction the target does not know becomes a call of its library function, as MIR's lowering does today |
| **B4** An error says where it is | each stage is checked against the one before; a program that fails is made small (`tests/reduce.py`) |
| **B5** Nothing to build | a Python library of a few files; a target or a method is a file of its own, outside the tree if one likes |

MIR has the ground for these: the table, the text, the interpreter, the conformance test made from the table. Its C writer is 610
lines and its WebAssembly writer 1,460.

**The test:** somebody who did not write MIR makes a back end for a small CPU (RV64I, say) from the documentation, in one file of about
500 lines, and it passes the conformance test. The number is an aim; nothing has been measured.

**Not promised:** code as fast as LLVM's or GCC's, nor as many CPUs. Going after either would cost what is above.

## 2. The stages

```
MIR (core, rt) --select--> LIR, virtual registers --allocate--> LIR, real registers --emit--> bytes, relocations
      |                                                  \-- schedule, before or after: optional
      +--> C, WebAssembly
```

C and WebAssembly are written from MIR: they have no registers to allocate. So there are **two ways to add an output**, from
MIR and through LIR, and the documentation begins with that choice.

| stage | from, to | checked by |
|---|---|---|
| `select(function, target)` | MIR to LIR | running both on the same input |
| `allocate(lir, target)` | virtual registers to real ones | a symbolic walk: each operand's register or slot holds the value it held before; and by running it |
| `schedule(lir, target)` | LIR to LIR | running both; the dependences the table gives |
| `emit(lir, target)` | LIR to bytes and relocations | reading the bytes back where the target can; the machine or an emulator |

- **A run of stages can be replaced by one function.** A method that selects and allocates together goes from MIR to real
  registers, and is held to the checks at its two ends.
- LIR before allocation is SSA with block parameters, as MIR. After it, a register is written many times, and blocks have no
  parameters. That is a property, as "no `py`" is; the verifier knows both.
- The checks after selection and after allocation tell an error in the table from one in the method.

## 3. A target

A Python file that makes a table, and beside it the `select` rules in MIR's text. There is no language of its own for it, as TableGen is LLVM's.

| part | what it says |
|---|---|
| registers | their names, classes, and which overlap |
| instructions | operands with their class, use or definition, fixed register, "the same as the first operand"; what else is overwritten; effects |
| meaning | what it does, as MIR's table says it, so that LIR runs on the interpreter with no machine |
| encoding | fields to bits, and the relocations |
| assembly | how `--asm` prints it ([mir-syntax.md](mir-syntax.md), section 1). Never read back |
| patterns | the MIR an instruction stands for: `select` rules ([mir-syntax.md](mir-syntax.md), section 3) |
| moves | a copy, a spill, a reload, a constant into a register |
| conventions | where arguments and results are, and which registers a call keeps |

An instruction that the parts cannot describe is made by **a function of the target's**. It is the same whichever method is used, and it
is counted: many of them say that the table lacks something.

A method never asks for a CPU by name. What it wants to know and the table cannot answer is a question to add to the table.

## 4. Methods

Two of each come with the library:

| | plain | in use |
|---|---|---|
| selection | one instruction for one | the largest pattern that fits |
| allocation | every value in a slot, reloaded at each use | linear scan |
| order | as it comes | none at first |

The plain ones are to be read, and are what a new CPU starts with. The ones in use have to be fast to run, since the JIT uses them. A new method
is compared with both.

A tool runs one set of programs with several methods and targets and prints, for each pair, the instructions executed (LIR's
interpreter counts them), the spills and reloads, the bytes, and the time to compile.

## 5. The abstract CPU

SPEC.md 10 wants one as the reference: no real machine, with an interpreter. Here it is a target like any other, **with
settings**:

- how many registers, and of which classes;
- a result that overwrites its first operand, as on x86;
- an operation that wants fixed registers, as x86's division;
- how wide an immediate may be;
- how few instructions there are.

With 4 registers it is a hard test of an allocator and with 32 an easy one. The random programs run on several settings. The
reference is one setting that never changes; its table is the example a new target is copied from.

## 6. What this asks of the JIT

- **The compiler inside the VM is this library, if the trial of [mir.md](mir.md) (step 0) allows it.** A second one in C++ would keep the
  experiments out of the JIT.
- **Values are numbers in memory and names in text and in the API.** The numbers are for the JIT's speed; an author does not see them.
- **The VM's frames are plain memory** ([mir.md](mir.md), section 5): `rt` lowers to loads and stores, and no back end has to make stack maps.
- An exit that can be changed later is a relocation kind, so a target has one more entry in its table, not a mechanism.

## 7. Order of work

After the trial of [mir.md](mir.md) (step 0), whose LIR is thrown away, and its step 1, which gives the tables their extensions:

| | step | done when |
|---|---|---|
| 1 | LIR's text and verifier; the abstract CPU with its settings | hand-written LIR runs |
| 2 | The plain methods, and the check of an allocation | the conformance test and the random programs agree with MIR's interpreter, on several settings |
| 3 | RV64 | the same under an emulator |
| 4 | Linear scan, patterns; the tool that compares | fewer spills than the plain one, and no difference in results |
| 5 | x86-64 | the same on the machine: what step 6 of [mir.md](mir.md) needs |
| 6 | The documentation, and the test of section 1 with somebody else | it passes |

**Nothing is called stable before step 5.** One CPU would shape the interfaces after itself; RV64 and x86-64 are far enough
apart to show where.

## Open

- **L1. Debug information and unwinding.** Lines come from MIR. DWARF and Windows' tables are not planned here.
- **L2. Vectors.** MIR has the types and no instruction.
- **L3. Where it lives.** It imports nothing of the compiler, so it could be a package of its own, with a name that is not a working one.
