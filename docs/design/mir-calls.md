# MIR's JIT: calls

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built as a trial**, off by default, on the branch `claude/05-mir-objects`. It follows [mir-vm.md](mir-vm.md), whose units left before a call. The figures are in [mir-bench.md](mir-bench.md), section 4.

## 1. What is called

The hot loops of the 34 images of [mir-bench.md](mir-bench.md) that are not taken for good, and the calls in them (counted from the bytecode, 2026-12-30):

| calls in those loops | |
|---|---:|
| of a known function, all of whose instructions a unit takes, at most 80 of them with what it calls itself, and no loop | 122 |
| ... of these, with an instruction that may be left behind one that stores | 40 |
| of a function that makes an object or a list, itself or by what it calls | 62 |
| of a method that several classes have | 31 |
| of a function with a loop, or another instruction that is not taken | 29 |

(The third row counts `NEW`, `NEWLIST`, `FUNC`.) So most are short and simple. The call itself is a large part of what they cost.

## 2. Two ways

| | the body goes into the loop | the loop is entered again behind the call |
|---|---|---|
| what is gained | the call, the return, and types and values on both sides | only what lies between calls is better code |
| what a call costs | nothing | live registers are written and read again |
| for | short functions that are known | any call |
| what is new | a way out from inside a function that was put in | a unit for each place behind a call; the callee has to return into it |

**The first is taken now.** The second is worth it for long bodies between calls; the counts above do not show many. It stays possible: today's JIT returns to an address in the frame (`jret`), which could be a unit's.

## 3. How a body goes in

**On the bytecode, before anything is translated** (`snkpy/inline.py`). The VM makes this easy: a function's registers begin at the caller's register A, where its arguments are. So in one frame of numbers the callee's register r is the caller's A + r, and nothing is moved.

```text
 the caller's code, its pcs as they were     a call becomes INTO: go to the region
 ... behind it, a region for each call       the callee's words at the same distances, registers + A;
                                             a RET goes to a stub: MOV A, r and back behind the call
```

The rest (types, liveness, versions, guards) sees one function. **No pass and no op learns of it.**

- **A declared variable's type** is asked by pc, as two functions may have the same register for two things.
- **A block that ends in `raise`** is not translated: the loop is left there.
- **A method**: if one function alone can be meant by the classes of the image, that one goes in, behind a guard that the object's class has it in that slot. (A module that is loaded later may bring another.)

## 4. The way out

Where a guard fails inside a region the interpreter has to find the frames that the calls would have made. The way out writes them:

- the caller's registers that are read later, as before;
- all registers of the callee's window: what is known and read later, else 0, since the collector reads some by their type;
- for each call that is open a frame: the function, where its caller goes on, its registers' place, the result's register. No way back into machine code (`jret` is 0): its return goes by the interpreter, which enters today's JIT again;
- the pc that it answers is the innermost function's.

These are stores in the cold part. **On entry a unit asks once whether so many frames and registers have room**, so a program that nests too deep gets its error from the VM as before.

## 5. Limits, to begin with

80 instructions with what is called, three calls deep, 62 registers together, no handlers in the callee, functions of the same image. (A callee may have a loop: the way out from its head is as any other.) Not a function that has an instruction a unit does not take, unless it is on a way to a `raise`.

## 6. Open (**[Proposed]**)

1. **Units that are functions** (designed since: [mir-functions.md](mir-functions.md)). Of the calls that still stop a loop most lead to long or recursive functions (`place_queen`, `advance`, `run_task`). Their time is in themselves, and a unit begins at a loop's head today. This is a larger step than the ones before.
2. **Several classes**: the record of what was met (mir-vm.md) could hold which function was called.
