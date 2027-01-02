# One list for typed code and dynamic code

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built on both back ends** (0.5, 2027-01-02). What a user sees is in [differences.md](../differences.md), "A list made by dynamic code and given where a hint says `list[int]`".

A `list[int]` and a `list[Any]` have different layouts. Until 0.5 a list of dynamic code that was given where a hint says `list[int]` was copied, and the copy's items were put back when the call
ended. What another thread appended meanwhile was lost without an error, and a list that typed code kept took no change by dynamic code. Now there is one list.

## 1. The rules

Decided by the owner: no copy; a value from dynamic code is tested when the program runs, and not converted without being asked; a list that happens to hold only ints may go as a `list[int]`.

1. **A list goes as it is, if each of its items is just one of the type**: an int for an `int`, no bool and no `IntEnum`'s member. Else it is a `TypeError` where it is given.
2. **While typed code has it, it takes such values only.** Another is a `TypeError` where it is put in, by whom ever.
3. **How long that is** says `Semantic.Given`, of each parameter: until the call ends (`LHold`, `LBack`), or for good (`LKeep`; what the analysis does not understand, a generator and an `async` function too).
   After that the list takes any value again.
4. **A function that only reads** (`LRead`) has a copy, converted, as before. Of a list that typed code has as that type already it has the list itself.
5. **A `list[Any]` of typed code** is the same list, whatever its items are in.

Not decided yet: whether a hint in dynamic code (`xs: list[float] = [0, 0]`) asks for a conversion, and whether `list[int]()` makes a list that is typed from the start. Neither is built.

## 2. The C++ path

What typed code holds does not change: a `ListObject<T>`, with no test more in any operation. What dynamic code holds is a `ListObject<Any>`, and that one *goes* (`list<Any>::go`, `list.hpp`):

- its items are converted into a new `ListObject<T>`, which typed code gets;
- its header's type becomes `went_type`, its shown size and capacity 0, and its block holds one hidden `Any`: the `FieldList` of the typed list (`HeapVec::leave`, `left`). `FieldList` is what an `Any` of a typed
  list was before.

So a way that looks at the size first (an index, an append with room) finds nothing and leaves for the slow way, which asks. The others ask the type: `typed_now(a)` (`any.hpp`) is the typed list that an `Any` is now, or null.
Typed code with a `list[Any]` comes to the same by `Went<Any>`, a table of functions that a program without dynamic code does not link (`went_ops`).

**And back.** A `FieldList` counts who holds the typed list (`state`): a change under way, typed code until its call ends, typed code for good. With none of them it is *loose*: a value of another type makes the list one of
`Any`s again (`loosen`), in place where no other thread has it, else as a new `ListObject<Any>` that the `FieldList` names (`next`). `Lends` gives back what a call was lent, also where it raises.

**Speed of dynamic code after that.** A loose list would stay slower to read. It becomes one of `Any`s again after as many operations as it has items (`touch`), or at the start of a loop, so that going and coming back cost no more than was done.

**Threads.** The items are copied as they are at one moment, converted, and the list goes under its lock only if it still has just those; else all is done again (`again_`). An operation that waited for the lock asks again once it has it
(`let_go`). One that changes a typed list is counted, so that the list is not made one of `Any`s under it (`ChangingTyped`).

## 3. The VM

The same with words in place of `Any`s: `went_words`, `RefPart` (vm.cpp), `take_list`, `hold_ref`, `release_ref`, `loosen` (dynamic.inc). Its threads take turns, so nothing there is atomic. A function that is lent a list is called by
`dyn_call` alone (`Func::lends`), which gives it back (`Lent`), not by a frame that the loop or the JIT pushes. `LLEN` in the JIT leaves for the interpreter at 0.

**A program that holds the VM** (border.inc). A list of the program's that typed code of a module takes goes to a typed list of the VM's, and the program's refers to that one through `typed_kind`; it comes back at the end of the call. A
loose one of the VM's that the program is given is one of `Any`s first, so that the program's typed code may take it. A list that typed code of **both** sides keeps cannot be: it is a `TypeError` where the second one takes it.

## 4. What is in a list

- **Lists in lists and in tuples** go with what holds them, each by the same rules, all tested before the outer one goes. They are held for good (`Given::Keep`).
- **Lists in a dict** that typed code takes go when the dict does, or when they are read from it. One form on the VM is left ([differences.md](../differences.md)): a list that dynamic code puts into the dict after typed code took that.
- A list in an `Any` without any hint that is given as a `list[list[int]]` is an error when it is compiled, as before.

## 5. Measured

One call, in ns unless a unit is given; the machine was otherwise idle. 2027-01-02.

| items | | 10 | 1,000 | 100,000 |
|---|---|---|---|---|
| a function that changes the list | C++, before | 139 | 9.2 µs | 1.79 ms |
| | C++, now | 43 | 42 | 58 |
| | VM, before | 758 | 27 µs | 2.68 ms |
| | VM, now | 87 | 85 | 72 |
| a function that only reads | C++, before | 29 | 1.34 µs | 165 µs |
| | C++, now | 33 | 1.57 µs | 182 µs |
| a str put in and taken out between two calls | C++, before | 183 | 12.0 µs | |
| | C++, now | 297 | 18.1 µs | |

The last is the worst case: the list goes and comes back at each call. Loops, `xs[i]` and `append` of a list that was never given, or was given before, take as long as before.

## 6. Tests

- `tests/modules/threads_lists_taken`: one thread appends while another gives the list, six ways, 40 rounds each, and nothing may be lost. Before, 30 to 40 rounds of 40 lost something in most of them. The lists come from `json.loads`, as the
  compiler would give others their type from the start. Under ThreadSanitizer too.
- `tests/taken_lists_random_test.py`: random programs that give lists and change them from both sides, against CPython.
- `tests/modules/softlists`, `tests/loading/fields_app.py`, `tests/border/app_lists.py`: each form once.
