# MIR and its backends (an experiment)

A first build of the language-neutral part of the backend note (`backend.md`, a draft
that is not in this tree yet), made ahead of the plan to test the design; [the report](../docs/design/backend-experiment.md)
says what it found, and [another](../docs/design/mir-step1.md) how ops and types came to be defined in MIR. Nothing in the compiler uses it, and it imports nothing of the compiler.
`snkbe` is the note's working name.

| | |
|---|---|
| `snkbe/ty.py`, `layout.py`, `ir.py` | types; the data layout and typed layouts; modules, functions, blocks, instructions, a builder |
| `snkbe/table.py` | the table of instructions: text, operand types, rule, meaning, of each |
| `snkbe/ext.py` | two sample modules of ops, in MIR: `gc::shade`, `sat::add` |
| `snkbe/lexer.py`, `parser.py`, `printer.py` | the text form |
| `snkbe/verify.py` | the verifier: what every pass may take for granted |
| `snkbe/bits.py`, `machine.py`, `interp.py` | the interpreter: arithmetic, checked memory, the walk |
| `snkbe/cfg.py`, `passes.py` | the flow graph; the pass manager |
| `snkbe/expand.py` | ops become their bodies, a language's types what they are made of |
| `snkbe/simplify.py` | constants worked out, what is unused taken out; no back end runs it by itself |
| `snkbe/ranges.py`, `params.py` | what integers a value can be, and the tests this decides; needless block parameters |
| `snkbe/loads.py` | what was read before, or just written, is not read again (in the VM's JIT alone) |
| `snkbe/either.py` | `a or b` and `a and b` of what is cheap to know are one branch; behind a branch its answer is a number (in the VM's JIT alone) |
| `snkbe/truths.py` | `and`, `or` and `not` of an `Any`'s `bool` are worked out on its word (in the VM's JIT alone) |
| `snkbe/thread.py` | a way into a test that is decided there goes straight on |
| `snkbe/lower.py`, `split.py`, `reducible.py` | the other passes |
| `snkbe/wasm/` | the WebAssembly writer |
| `snkbe/cgen.py` | the C writer |
| `snkpy/natives.sig` | the types and effects of the VM's natives ([report](../docs/design/mir-step2.md)) |
| `snkpy/` | an extension: Python's operations, and the VM's bytecode to MIR ([report](../docs/design/mir-step3.md), [guards](../docs/design/mir-step4.md), [`Any`](../docs/design/mir-any.md)). `snkbe` knows nothing of it |
| `snkbe/flat.py`, `shape.py`, `tidy.py` | a function held in numbers, for whoever has microseconds ([report](../docs/design/mir-fast.md)) |
| `snkpy/unit.py`, `mir_lib.py`, `vm/` | a loop as a unit that the VM enters, and what the VM holds of it ([report](../docs/design/mir-vm.md)) |
| `snkgen/` | what back ends for machine code share: rules chosen, registers, rows of instructions, a check ([layout](../docs/design/mir-x64.md)) |
| `snkx64/` | x86-64: its instructions, its rules, bytes and text |

The tool (CPython 3.14, from this directory):

```
python -m snkbe check tests/cases/sum_to.mir           # verify, and print it back
python -m snkbe run tests/cases/control.mir fib 12     # on the interpreter
python -m snkbe wasm tests/cases/sum_to.mir -o sum_to.wasm
python -m snkbe c tests/cases/sum_to.mir -o sum_to.c
```

The tests need node, clang and gcc on the path:

```
python tests/bits_test.py           # the arithmetic against CPython's integers and struct
python tests/cases_test.py          # hand-written modules, whose comments say what they do
python tests/conformance.py         # every computing instruction, type and edge value, from the table; --backend x64: as machine code
python tests/fuzz.py --seeds 0:400  # random programs: interpreter, WebAssembly and C agree
python tests/reduce.py SEED         # makes a random program that fails small
python tests/ops_test.py            # ops and types defined in MIR: names, passes, what is refused
python tests/py_test.py --table     # the VM's bytecode through `snkpy`, against the VM (needs the compiler built)
python tests/any_test.py --table    # dynamic code, in the general and the guarded form
python tests/natives_test.py [IMAGES]     # the natives' signatures, against the VM's own and against calls
python tests/types_count.py IMAGES       # how many registers' types the bytecode tells; coverage_count.py: functions translated
python tests/x64_test.py --seeds 0:200   # machine code against the interpreter and the VM (x86-64 alone)
python tests/insts_test.py               # x86-64's instructions, a line each in `snkx64/insts.py`: their bytes against LLVM's, what they read and write by running them
python tests/alloc_test.py [IMAGES]      # every value is where it is looked for (`snkgen/check.py`), and rules write what they say (`snkx64/check.py`); --show SEED: an allocation as text
python tests/linking_test.py        # layering, two modules, line table, deep graphs, same bytes
python bench/measure.py             # sizes and times
python bench/anys.py SHVM           # dynamic code through C, and by the VM with its JIT
python bench/x64.py SHVM            # machine code against clang and the VM with its JIT
mypy --strict -p snkbe -p snkgen -p snkpy -p snkx64
```

`tests/subset_main.py` is the library as one program of Snakehead's subset. With `snkbe/` copied
beside it, `snakehead check` accepts it, and `snakehead run` prints what CPython prints.
