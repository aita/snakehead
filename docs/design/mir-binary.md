# MIR's binary form

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (2026-12-28; that it is binary is decided). Nothing is built.

```
text  <->  MIR in memory  <->  binary
people, tests    passes, JIT       kept on disk, carried by a program for its JIT, a cache
```

MIR in memory is the middle; the other two are ways of writing it down. **Through either one, the same module comes back.** That is their test,
on every module of the conformance test and on the random programs. What a module holds and how its text looks is [mir-syntax.md](mir-syntax.md)'s.

**Why not S-expressions?** They would have to be read as text too: letters, names to look up, numbers to convert. Their strength is that a parser is
soon written and that people can read them, and there is a text already. A procedural macro works on the data in memory, so it gains nothing.

## 1. The form

A file is an array of little-endian 32-bit words: a head with a version, then sections, each with its kind and its length.

| section | |
|---|---|
| **operations** | the names of those the module uses, `core::add`, `py::int::add`, and the version of each dialect |
| strings, types, structs, facts | tables, named by index |
| globals, externs, functions' heads | |
| code | each function apart, with a table of where it starts |
| ops, rules | a module that defines them |
| names, source lines | may be left out |

| | |
|---|---|
| an instruction | a word with its operation and its length in words; then types, operands, settings. The table of instructions says which |
| a value | a number, in the order of definition: parameters, then results. A result's own number is not written |
| a block | a number, its parameters' types, its instructions |
| a constant wider than a word | in a table |

- **An operation's number is the module's own.** There is no list of numbers for all of MIR, so adding an operation, or putting the table in another order, breaks
  no file. For an extensible IR this matters most.
- The length lets a tool that does not know an operation step over it. The compiler does not: what it does not know is an error, as in the text.
- **A JIT reads the functions that are hot,** and no others.
- Reader and writer are made from the table, so a new operation needs no code here.
- Words and not numbers of variable length, for speed. If the files are too large, that is changed or they are compressed; it is measured first.

## 2. In memory

Numbers and arrays as well, so that reading is little more than copying; but not the same bytes, since passes put instructions in and take them out. The Python
API shows objects with names ([lir.md](lir.md)).

## 3. What is trusted

- The reader checks every length, index and number before it is used. A broken file is an error and never a crash.
- What it read goes through the verifier like any module. Whether a program may skip that for a file it was linked with is open (B1).
- **No promise of compatibility while Snakehead is 0.x.** Another version is refused, and the file is made anew.

## Open

- **B1. The verifier in a program with a JIT:** always, or not for the general form that was linked in and verified when built.
- **B2. LIR** in this form: only wanted for a cache of compiled code, which nobody has asked for.
