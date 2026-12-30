# Step 0 of MIR: to be thrown away

The trial that [the report](../../docs/design/mir-step0.md) is about: a loop's bytecode to MIR, to x86-64, in typed Python that
Snakehead compiles and `shvm` holds.

```
python backend/step0/build.py --snakehead EXE -o DIR      # DIR/shvm, with the compiler in it
SNAKEHEAD_VM_MIR=1000,stats DIR/shvm prog.shbc            # ,dump: the unit after each step; more in runtime/vm/jit/mir0.inc
python backend/step0/test.py --shvm DIR/shvm --snakehead EXE two|random|lose|corpus
```

| | |
|---|---|
| `code.py` | the data structure and its text, for MIR and LIR |
| `front.py` | bytecode to MIR: blocks, how each register is read, SSA |
| `lower.py` | `py` to machine integers and guards; facts; dead code |
| `x86.py` | selection, a linear scan, exits, bytes |
| `unit.py`, `shim.cpp` | the way through, and what the VM calls |
| `../mir0_lib.py`, `../mir0_main.py` | the program that is linked in; the compiler by itself, timed |
