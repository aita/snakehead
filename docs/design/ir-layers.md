# The compiler's forms of a program, looked at together

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: decided by the owner** (2026-12-30; section 8), L2 with a trial against L1 (section 7, step 5). Nothing is built. The details that section 8 does not name are **[Proposed]**. The owner, on design C of [bytecode-aot.md](bytecode-aot.md) (6.4), one rich form of bytecode from which the VM's image is made: 「Cは良さそうだがやるならIRの階層を見直したい」, C looks good, but if it is done the layers are to be looked at again.

**Names.** 「HIR は H1 と H2 にする」: the HIR is H1 and H2 and nothing else. What `hir-check.md` calls H3, lowered for C++, is **CppIR**: data between H2 and the C++ tree, of the way out to C++, and no HIR. Whether it is a tree or tables is that part's own choice.

Pages on other branches: `hir-check.md` (`claude/05-hir-check`), `mir-routes.md` and `mir-step2.md` (`claude/05-mir-step2`), `mir-step3.md` and `mir-step4.md` (`claude/05-mir-step4`), `bytecode-opt.md` (`claude/05-inline`).
Lines of code are counted where they exist; what does not is marked *est.*, a guess.

## 1. In short

- **With all that is planned there would be nine forms** of a program. One of them need not be made, the rich bytecode as a file. One, H3, is no form of the HIR but the C++ way's own business, CppIR. Two more, MIR with `py`'s macros and without, are one form in two stages.
- **The largest thing done more than once is taking the tree apart**: evaluation order, `finally`, `with`, comprehensions, generators, conditions into jumps. The VM's generator does it, and MIR's front end from the HIR would do it again. (C++ has statements of its own and needs it only in part.)
- **Decided: that is done once, in memory** (L2): H2, the typed tree, becomes a flat list of instructions, *the flat form*, with the facts of the analyses beside them. The VM's image and MIR are both made from it. It is what is good in C, one form and one generator, without what made C dear: a file format, claims with a
  check, analyses written again.
- **It begins with a step that pays by itself and risks little**: the generator's own code buffer becomes that form, with every image the same byte for byte. The inlining for the VM waits for just that.
- **C stays one step away**: to write the flat form to a file, with the check, if images without source are ever to be compiled.
- **What I do not know** is whether MIR from the flat form is less work than from H2 at once. By my guess it is even. So there is a trial on seven functions before it is settled (section 7, step 5).

## 2. Today

```text
 source
   |  parser
 SYNTAX TREE ------------------------------------------ formatter; hints found by inference are written into it, and it is loaded again
   |  (claude/05-hir-check: H1, names resolved, one tree more; stages 1 to 3 done)
   |  checker, 18,800 lines
 HIR  (H2, with what is to be CppIR mixed in) <--> JSON
   |  analyses -> rewrites (a switch for the VM) -> analyses again
   |
   +-- lowering, 13,500 --> C++ TREE --> C++                                       ships
   +-- generator, 5,100 --> VM's IMAGE --> interpreter, baseline JIT               ships
                                 +-- front end, experiment --> MIR: py --> core    the JIT to come
```

**What was planned on top, each for a good reason**: H1 (in work), H2 apart from what is for C++ alone, there called H3 (`hir-check.md`, stage 8), the rich bytecode or a full image (C or A), and MIR from the HIR ahead of time. Taken together:

```text
 syntax tree, H1, H2, H3, C++ tree, rich bytecode, VM's image, py, core
```

## 3. What each form has and drops

| form | has | drops | who needs it | verdict |
|---|---|---|---|---|
| **syntax tree** | the source's form, places, hints as text | spaces, comments (kept aside for the formatter) | parser, formatter, inference (it writes hints here), all that runs while a module is loaded | stays |
| **H1** | what each name is; sugar that is only spelling is one node | the choice of how it was written | the checker; later front ends of other languages | stays |
| **H2** | types, resolved calls, conversions written out; still loops, `with`, comprehensions, `finally` | hints, overloads that were not chosen | analyses, rewrites, `snakehead emit hir`, and all back ends | **the middle of the compiler**: what is worth knowing of a program is found here |
| **CppIR** (was H3) | C++ names and forms, `two_phase`, `raw`, sites' numbers, comprehensions as loops with hidden locals | | the lowering to C++ alone | **not HIR** (decided): it is the lowering's, which nothing else reads |
| **C++ tree** | C++ statements and expressions | Python | the printer, splitting into files | stays; 144 lines of types |
| **flat form** (new, in memory) | instructions with typed registers, jumps, handlers, places in the source; the facts at the instruction they are of | nested statements | VM's image, MIR | **new; takes the place of the generator's code buffer** |
| **rich bytecode**, full image | the same, in a file | | ahead of time | **not made**: the flat form is it, without the file |
| **VM's image** | what the interpreter runs, small, versioned | exact types of some registers, facts, what the VM cannot run | VM, JIT, boards, plug-ins | stays, a leaf: nothing in the compiler reads it but the JIT |
| **MIR** with `py`'s macros | operations of Python as macros, SSA | the variables' names, but for debugging | ahead of time and the optimising JIT | stays; **one form in two stages**, not two forms |
| **MIR, core** | machine integers, memory, calls | Python | passes, back ends, the C compiler | the same |

**What CppIR is made of.** What `hir-check.md` lists for it is of two kinds. *Decisions* (`cname_`, `two_phase`, `raw`, a site's number, which default `__str__` is used) are answers about a class, a variable or a call. *Expansions* (a comprehension as loops with a hidden local) are what the
lowering does with every other statement already, on the way to the C++ tree. Tables that the lowering fills when it begins would be enough for the first, and the second needs nothing new; a tree would be written, walked and tested for one reader. But that is seen by nobody outside, so it can be chosen, and changed, where it is
written. If one expansion turns out to be wanted by the flat form as well, it is a rewrite from H2 to H2.

**Why the flat form is worth being one.** The generator has it today, unnamed: a buffer of words and four lists beside it (lines, handlers, registers' types, jumps to be patched). The inlining pass had to read those words back into instructions, and its author asks for "the compiler's own code before it is written out" (`bytecode-opt.md`, 7).

## 4. After

```text
 source
   |  parser
 SYNTAX TREE ---- formatter; inference
   |  names (H1.Lower)
 H1 <---- another language, later      } the HIR
   |  checker                           }
 H2 <--> JSON                           }
   |  rewrites, once for all back ends <---- the JIT's record (bytecode-aot.md, 5.1)
   |  analyses, once ----> FACTS, by node
   |
   +-- lowering: CppIR --> C++ TREE --> C++
   |
   +-- flattening, once --> FLAT FORM, with facts
                               |
                               +-- for the VM: calls taken in, operations of dynamic code for what the VM lacks,
                               |   encoding --> VM's IMAGE --> interpreter, baseline JIT
                               |                    |
                               |                    +-- front end --+
                               |                                    +--> MIR: py --> core --> C, native, WebAssembly; optimising JIT
                               +-- front end -----------------------+
```

- **The two front ends are one, for the most part.** The image's instructions are a part of the flat form's, by the same names and the same table of types and effects (`mir-step2.md` has 659 natives in one already). The JIT's reads fewer of them and has guards; the other has facts.
- **The flat form can say what the VM cannot run**: a `set.add` on a `set[int]`, a thread's start, more than 256 registers, ints of 64 bits. The way to the VM turns these into operations of dynamic code or refuses them, as the generator does today where it meets the type.
- **No check, no claims, no versions**: it is made and read in one process. A dump of it as text is for tests.
- **The requirement of bytecode-aot.md, that nothing be lost**, is met more cheaply: the facts are the analyses' own answers on H2, asked for while an instruction is made, as the lowering asks for them.

**Is that still "the HIR to MIR"?** Yes. The owner's measure was that ahead of time starts from the HIR unless bytecode has a large advantage. Here it starts from H2 and has its facts; the VM's image is no part of the way.

## 5. What is done once, and where

| | today | after |
|---|---|---|
| names found | in the checker, by text, at each use | H1 (`hir-check.md`, stage 4) |
| `simplify`, `fuse`, `concat`, `probe`, `bounds` | on the HIR, with a switch for the VM | on H2, **no switch**: what the VM wants otherwise (a sum of floats left whole, chains of at most 32 pieces) is decided on the way to the image |
| inner loops in two versions; the tests that the JIT's record suggests | on the syntax tree of dynamic modules; planned | on H2, for all back ends |
| the classes that a dynamic call may meet (`known_classes`) | in the lowering to C++ alone | on H2, as tests: MIR needs them as well |
| analyses: effects, escapes, ranges, relations, threads | on the HIR, twice where a rewrite changed something | on H2, the same. **They stay there alone**, but for the next row |
| **ranges** | on the HIR, and `ranges` on MIR | **both, on purpose**: on H2 for `@noalloc`, for C++ and for fields; on MIR for what macros become when they are written out. H2's answers are handed to MIR as its starting points |
| evaluation order, `finally`, `with`, conditions into jumps | generator; a part in the lowering; again in a front end to MIR | the flattening, for the VM and MIR. C++ keeps its own, as it writes statements |
| calls taken in | C++: clang, told by `small.ml`. VM: an experiment | clang; **the flat form's last step for the VM**; MIR by itself. Not once for all: each has another measure of size, and tracebacks that differ (bytecode-aot.md, 6.5) |
| dead moves, jumps to jumps | experiment on images | the way to the image; MIR's own passes |
| the quick copy of a loop, giving back big ints, roots | the lowering to C++ | there; on MIR they are passes over values that live. *Not shared*: they are about C++'s and MIR's own forms |
| arithmetic of fixed widths, jumps by a table | the JIT; not built | the encoding for the VM; MIR's back end |

## 6. Alternatives

| | what | for | against |
|---|---|---|---|
| **L0** | leave it: H1, H2 with C++'s marks in it, two ways out of it, and a third from the HIR to MIR | nothing to move; the checker's move goes on | the tree is taken apart twice; C++'s marks stay in what others read, which is not what is decided |
| **L1** | H2 clean, CppIR in the lowering, **each back end from H2** | the simplest picture; the VM's generator is not touched; ahead of time free of anything the VM wants | the flattening written twice, and with it order of evaluation and `finally`, where the faults are; two front ends to MIR that share only their macros |
| **L2** (decided) | as L1, and **the flat form** between H2 and both the image and MIR | once; one front end for the most part; a place for the VM's inlining and the record's places | the VM's generator is changed while it ships; the flat form has two masters |
| **L3** | design C: the flat form **as a file**, with claims and their check | images without source can be compiled; a wrong fact is found | the dearest: 10,000 to 15,500 lines (*est.*, bytecode-aot.md, 9.1), and no use for it today |
| **L4** | the VM's image **from MIR**, `py`'s operations not expanded | one form fewer than L2: the flat form is MIR's first stage | `py` has 14 operations and would need 150 or more; SSA has to be turned back into registers, which made the code a third longer in a rough trial (bytecode-aot.md, 6.4); what ships would wait for an experiment. MIR is in Python, and the compiler that ships is in OCaml |

**What it takes** (lines, *est.*):

| | L1 | L2 |
|---|---|---|
| C++'s marks out of H2, into CppIR | 1,500 to 3,000 changed | the same |
| the generator: a list of instructions, an encoding | 0 | 800 to 1,500 changed or new |
| ... words for what the VM lacks, and their way to dynamic code | 0 | 1,000 to 1,500 |
| front end to MIR, ahead of time | 4,000 to 6,000 | 2,000 to 3,000 more than the JIT's |
| the JIT's front end | 1,500 to 2,000 | 1,500 to 2,000, shared |
| **together, without CppIR** | **5,500 to 8,000** | **5,300 to 8,000** |

**So L2 does not win by the amount of work.** It wins by having the meaning of `finally` and the order of evaluation in one place, held by the VM's tests on every program; and because its first step is wanted anyway. If the trial shows that what MIR needs of the flat form differs much from what the VM needs, L1 is right,
and the steps before the trial are not lost.

**L4 is where L2 may end**: if the flat form uses MIR's own data structures, it is MIR's first stage, before the variables are SSA. That can be decided once the compiler is in Python, and nothing in L2 stands against it.

## 7. The order

| | step | touches | waits for | it is right when |
|---|---|---|---|---|
| 1 | **`claude/05-hir-check` into 0.5**: H1, stages 1 to 3. Then the names used (stage 4), at its own pace | checker | the owner | the HIR as before: 5,046 programs are compared by its test |
| 2 | **One table for built-ins and natives**: a name of its own for each, types, effects, C++'s name, the VM's. From `natives.sig`, `natives.def`, `verify.cpp` and the 272 that the HIR knows by a C++ name only | HIR's `builtin`, `vmgen.ml`, `verify.cpp`, MIR | | C++ and images byte for byte the same |
| 3 | **The generator writes a list of instructions**, and an encoder makes the image of it. Each instruction has its place in the source | `vmgen.ml` | | **every image byte for byte the same** |
| 3a | the table of places for the JIT's record (P1, 0.5); calls taken in for the VM, on that list | | 3; for the inlining the owner's word | their own tests |
| 4 | **Facts by node, and the ledger** (bytecode-aot.md, 6.3) | analyses, lowering | | C++ the same |
| 5 | **A trial**: the seven functions of `bench/vm_jit/typed.py` to MIR, once from H2 and once from the flat form | `backend/` | 2, 3 | the VM's results; lines and what was awkward, side by side. **L1 or L2 is settled here** |
| 6 | **CppIR out of H2**, one kind of node after another (`hir-check.md`, stage 8); a verifier of H2 (stage 7) before it | HIR, lowering, generator | 1 | C++ byte for byte the same |
| 7 | the rewrites without the VM's switch; `known_classes` and the versions of loops on H2 | `opt/`, lowering | 3, 6 for a part | outputs the same; speed measured |
| 8 | ahead of time by MIR | | 5, 0.6 or later | bytecode-aot.md, 6.3: nothing lost against C++ |

**With self-hosting.** The compiler that ships is in OCaml, the port written by hand is frozen, and `python_of_ocaml` translates the OCaml into its place (`hir-check.md`, stage 5). So:

- **Steps 1 to 4 and 6 are made in OCaml**, and reach Python by the translator. They must keep to what it translates.
- **2, 3 and 4 before the compiler compiles itself**: small, each with a test for sameness, and the translated generator is then the new one at once.
- **6 is the largest and has no hurry.** MIR's front end can pass over C++'s marks, as the VM's generator does today. It is better done when few fixes still come over from 0.4, since it touches what they touch.
- **MIR is in Python.** Until the compiler is, the trial of step 5 reads H2 as JSON and the flat form as a dump. That is why ahead of time by MIR is after self-hosting in any case.

**What is not to be done at once**: 1 and 6 (the first one's test is that the HIR stays the same, and the second changes it), and 3 and the inlining.

**Each step can be the last.** After 3 the VM has gained, after 4 the tests, after 6 a clean H2 for tools and other languages.

## 8. Decided

By the owner, 2026-12-30, as passed on by the session that coordinates the work: 「推し通りにする」, as recommended, for I1, I3 and I4.

- **I1. L2**: the flat form, in memory, between H2 and both the VM's image and MIR. The trial of step 5 compares it with L1 and settles it for good.
- **I2. The HIR is H1 and H2** (「HIR は H1 と H2 にする」). What was H3 is CppIR, a name given by the coordinating session at the owner's wish (「名前は考えて」); tree or tables is left to the way out to C++. `hir-check.md`'s table of three layers and its stage 8 need the new name; that page is on its own branch and is not changed here.
- **I3. Steps 2 and 3 in 0.5, before the compiler compiles itself**: the one table of built-ins and natives, and the generator's list of instructions.
- **I4. No rich bytecode as a file** (L3), until images without source are to be compiled.
- **So ahead of time by MIR starts from the HIR**, from H2 by way of the flat form (B9 of [bytecode-aot.md](bytecode-aot.md)).

**Open**: whether calls taken in for the VM come into 0.5 (step 3a). The owner put that off until the design of the bytecode was decided, which it now is.

## 9. What is not known

- Whether the flat form serves MIR well: handlers and generators are the test, and the trial's seven functions have neither. One of each is to be added.
- Whether the sizes above are right. Only the parts that exist were counted.
- What the flat form costs in the compiler's time and memory. The generator makes the same instructions today, as words.
