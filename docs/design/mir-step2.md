# MIR, step 2: the natives' signatures

A report on step 2 in the order of work of `mir.md` (a draft that is not in this tree yet). It was done after steps 3 and 4, which showed what it is needed for. The code is an experiment in `backend/`, which nothing in the compiler uses. **No file of the
compiler or of the VM was changed.**

**The step's condition is met:** the count of `mir.md`'s section 6 is made again, by a script in the tree. Of what the bytecode writes into registers, the type is known without a run:

| of 1,503,452 writes, in 47,901 functions of `tests/corpus` and `tests/cases` | exact | an object, of what is not known in full | not known |
|---|---:|---:|---:|
| without signatures | 84.7% | 3.3% | 12.0% |
| **with them** | **92.6%** | 5.3% | **2.1%** |

(`mir.md` had 84.1, 3.3 and 12.6%, and 94.1% as the upper bound, if each native gave one exact type. Its images were older and fewer.) What is still not known: what a generator yields, the items of tuples made from that, and what a function value returns.
A list or a dict that was just made counts as "not known in full", since its instruction does not say of what.

**What it does for the translation** (`snkpy/front.py`): 24,110 of the 47,901 functions are translated with the signatures, 16,274 without, 50% against 34%. They are translated; only those of the tests were run.
A good part of what is refused now has handlers (6,219 functions).

## 1. The signatures

`backend/snkpy/natives.sig` has a line for 659 natives, of which 101 are the C functions that `stdlib/` calls:

```text
str.zfill                  si>s       allocates
dict.next_pos              ..>i       reads(dict) raises
math.sqrt                  f>f        raises
```

- **The types**: of 224 natives they were there already, in `runtime/vm/verify.cpp`, for modules that a program loads. Its letters are used here. For the others the result was read from `vm.cpp`; their parameters are not written down (`..`).
- **Results that depend on an argument** need few rules: the first argument's type, its items', a dict's key or value, and one native (`dict.item_at`) whose third argument says which.
- **The effects**: 157 natives have some, of strs, numbers, `math`, lists and dicts. None written means anything, as for a call that is not known.
- 27 natives have no line: `attr.set`, `reflect.`, `pickle.`, most of `log.`, `dict.no_key`.

**Not in `natives.def`, as the note had it.** The compiler reads that file, and others work on it for 0.4.0. **[Proposed]** The two become one when this leaves the experiment, and `verify.cpp`'s table is made from it.

**The constants' tag was not needed.** A constant that is a float or an `Any`'s word is told apart by the instruction that reads it ([mir-any.md](mir-any.md)), so the image stays as it is.

## 2. Are they right?

`backend/tests/natives_test.py` holds them against what else is known:

| against | |
|---|---|
| `natives.def`, and the C functions' own declarations | every name is there, each C function gives its type |
| `verify.cpp` | its 224 rules are the same here, letter for letter |
| `SNAKEHEAD_RAISES`, by which the runtime marks what may raise | no native that is said not to raise calls such a function. This found three (`math.atan`, `asinh`, `tanh`), which are marked though they cannot |
| 126,391 calls of 634 natives in the images | what is passed has the type that is written, and the result is used as the type it is said to be. Two were wrong at first (`struct.number`, `attr.get`) |

**The effects are the weak part.** That a native reads or writes only what it says is not tested by anything but reading. A wrong one would let a pass move or drop a call that it must not. No pass does that yet but dropping a call whose result nobody uses. **[Proposed]** Before one does, a debug build of the VM that notes what
each native touches.

## 3. Also done

- The four signatures that were written by hand in `front.py` are gone.
- Some forty instructions, of strs above all, became one call of the runtime each, and `raise`, fields that are bools and unions are taken. Four functions that use them were added to the tests, and run with each guard failing, as the others.
- `snkpy/flow.py` finds the types for every instruction; the count uses it, and the translation for what is the same in both forms.
