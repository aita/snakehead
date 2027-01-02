# The recursion limit and the native stack

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (the stack alone since 2027-01-01). Not built: what "Later" says.

SPEC.md 4.3 says what a program sees; this note says how it is built and what was measured.

**In short.** Compiled code counts no calls. A function's entry compares the stack pointer with one address,
`Context::stack_low`: the lowest that the recursion limit and the thread's stack allow. The limit `n` is worth `n` times 8 KiB
of the stack, so `sys.setrecursionlimit` works, no recursion ends in a crash, and the test is two instructions with nothing to
undo at the function's end. WebAssembly and a microcontroller count activations, and the register VM its frames.

## Why no count

Until the end of 2026 each entry also counted the activation down and each exit counted it up again, so that the 1001st raised.
The owner decided on 2027-01-01 that a recursion too deep must be an error and that the depth need not be exact. What the count
cost, in the checker translated from OCaml (functions that call and do little else; release, a profile of its own for each):

| | with the count | without |
|---|---:|---:|
| instructions, `std_re_names` | 3,321 million | 3,214 million |
| time, four large programs, to the OCaml's | 1.31 | 1.23 |
| time, all 2,923 programs, to the OCaml's | 1.11 | 1.06 |

- **PyPy's way** is the same idea: its limit is reckoned in bytes of the stack, 768 for each. 8 KiB here, so that a program that
  recurses less than `n` deep under CPython is not stopped: the largest activations of the tests take 3 KB in the dev profile. The
  default's 1000 are so the 8 MiB that the first thread has.
- **Not taken: a limit that does nothing** but be given back. It is as fast, but a program that raises the limit on a thread
  with a larger stack, and one that lowers it, should see it work.
- **Not built: the interrupt check in the same test** (a request writes `stack_low`, as another thread's new limit does). A build
  with `interrupt-checks = false` has no such check at all, which took 3% off the checker's instructions: that is the most this could
  give, and only to programs that keep the check.

## How it is built

- **The test** is `count_in()` (`runtime/include/snakehead/errors.hpp`), in `enter()`, `enter_and_poll()`, `resume()` of a
  generator and `recursion_guard` of generated methods. On x86-64 with clang and GCC it is a line of assembly, as
  `__builtin_frame_address` keeps a frame pointer in each function that asks for
  it. Elsewhere the address is the frame's (`__builtin_frame_address`, MSVC's `_AddressOfReturnAddress`), not a local's:
  AddressSanitizer keeps locals in a stack of its own when it looks for uses after a return.
- **Levels of calls of dynamic code** (`Context::level`, `snakehead::call_level`): a list written in an operation of dynamic code
  (`h.xs = [1]`) is handed over, not copied, and that holds for the operation's own conversions, not for those of the code it calls
  (`dynamic.hpp`, `hand`). The count of the depth told the two apart. Now a function that converts dynamic code's values counts a
  level for that alone (`Decls.of_dynamic_code`), and so does a generator's resumption; other functions count nothing.
- **A function that calls nothing** tests nothing (`Effects.leaves`: numbers, strings, fields,
  elements, an object made of its arguments, a built-in exception raised, other such functions called; no other function
  of the program, no host, no loop; a frame of at most 64 KiB by a count of its operations, below, those of the functions
  it calls in it), so it raises no RecursionError and its callers need no test after it for one. No recursion passes
  through it, and its caller keeps 256 KiB of stack free. It was made when the depth was counted, whose word in memory each of two small
  functions in a loop's body changed; it still saves the test, and the callers' tests for its exception.
- **The count of a frame** (`Effects.frame_bytes`): 640 bytes for each operation and three times its value's size. Without
  optimisation the locals of every runtime function inlined into the body stay in its frame. Measured with 20 of each
  in a function, bytes for one, clang 18 (GCC 13): `xs[i] += k` 624 (184), `k ** k` 557 (172), `xs[i] = k` 304 (80),
  `k // k` 256 (56), `k + k` 176 (56), `xs[i]` 176 (49), an object of two fields 192 (72), a field read 16 (0). MSVC was not
  measured. So a function of some hundred operations tests again, and one that passes has 192 KiB of the
  256 KiB left at least by the count.
- **A limit set while other threads run**: `sys.setrecursionlimit` writes the process's limit and then, in every other
  thread that has run script code, the highest address as `stack_low`. That thread's next test fails, looks again
  (`detail::count_slow()`) and works its `stack_low` out of the new limit. So the fast test reads nothing shared.
- **`stack_low`** is set at each host entry (`detail::enter_stack()`): the limit's bytes below the entry nearest to the stack's top, or
  the stack's end and what stays free above it, whichever is higher. The bounds are looked up once for each thread:
  `pthread_getattr_np` on Linux; the first thread's from where the program's name lies on it (`AT_EXECFN`) and `getrlimit` (256 MiB where it is
  unlimited), `pthread_get_stackaddr_np` on macOS, `GetCurrentThreadStackLimits` on Windows. 256 KiB above the end stay
  free, a quarter of the stack where that is less: for what the runtime calls between two tests, the
  raise and its traceback, and host functions.
- **A stack the host made.** An entry whose address is outside the known bounds takes 512 KiB below itself to be there; an entry inside
  it on the same stack has what is left of them, and one that begins at most 32 KiB below them has nothing. `snakehead_set_stack(low, size)` (`host.h`) gives the bounds; the host calls it after each
  switch. (Before, only the count guarded such a stack: 1000 activations of any size.)
- **The runtime's recursions over nested values** (`==`, order, hash, `repr` in `dynamic.cpp`) test the
  stack alone (`nested_too_deep()`). `repr` cut what was nested deeper than 100 to `...`; it now shows it whole, and a
  list or dict that holds itself as `[...]` or `{...}`, as CPython does.
- **WebAssembly**: the stack that runs out is V8's, which cannot be read. The limit under way is at most 200, and the largest
  functions of dynamic code count as more than one (`LargeFrame`, `runtime/src/dynamic.cpp`): `sorted()` with a key that
  sorts again ran out of V8's stack at 85 rounds in the dev profile, 11.6 KB each, before the count came to 200.
- **The register VM** has its frames in a fixed array: 1001 by default, and in a 64-bit VM room for 50,001 (`SNAKEHEAD_VM_MOST_FRAMES`) and 2,097,152
  registers: 41 a frame at that depth, so a function of more locals and temporaries reaches its `RecursionError` sooner. That is 22 MB of zeros in
  bss, which Linux and macOS give no memory for before a recursion gets there (`vm_jit_test.py` looks at what a program that does nothing holds). Windows counts it to what the process has
  committed, 13 MB more than with the 524,288 registers there were at first, though it too gives no page before it is touched. `frame_limit` is at most that, and its compiled code (the
  JIT's) compares with `frame_last`. Its walks of nested values, which recurse in C++, test the stack.

## Why 1000

- **CPython's default is 1000**, so `sys.getrecursionlimit()` gives the same number. The depth at
  which it raises is a listed difference (8.1 item 3).
- **The stack for it** is there on every target (8 MiB on Linux and, by a link option, on
  Windows). On WebAssembly the browser's stack holds fewer, hence 200 there.
- **`sys.setrecursionlimit` was rejected** until the stack check: a higher limit without one trades a
  catchable exception for a crash, with no report and no `finally`.

## What it cost

A program that walks a tree recursively fails on a tree of some hundreds of levels under the
default. In the ported C++ printer (docs/design/self-hosting.md) a sum of 800 terms and an `elif`
chain of 600 raised `RecursionError`, where the OCaml compiler prints them. Every pass of a compiler
is such a walker. CPython has the same limit, and such programs begin with
`sys.setrecursionlimit(...)`.

## What was measured

Linux x86-64, clang 18, a stack of 8 MiB, the limit set beyond reach: the deepest recursion that
returned, and the stack an activation took.

| Recursion | dev: depth | dev: bytes each | release: depth | release: bytes each |
|---|---|---|---|---|
| a function of one int | 10,394 | 806 | 104,462 | 80 |
| a `match` over a tree, with strs and a list | 3,501 | 2,393 | 23,693 | 353 |
| `==` of a nested dataclass (generated) | 14,420 | 581 | 258,683 | 32 |
| `hash` of one (generated) | 16,861 | 497 | 129,841 | 64 |
| `repr` of one (generated) | 10,394 | 806 | not measured | not measured |

So no single number is safe and useful: 3,500 is the most the dev profile could promise for a
function of ordinary size, and a function with more locals takes more.

**What is tested.** `tests/runtime/stack_limit.cpp`: that a limit allows at least as many activations as it says and no more of the
stack than it is worth, on the first thread and as another thread changes it; a limit of 2,000,000,000 with an endless recursion on the first
thread, on a thread of 512 KiB, on a stack of 512 KiB the host made and on one whose bounds it did not give, there through
entries inside one another too; also with AddressSanitizer.
`tests/cases/recursion_limit.py`, `recursion_limit_deep.py`, `recursion_leaf.py`, `recursion_caught.py`, `threads_recursion_limit.py` and
`threads_limit_lowered.py`, which printed depths before.

## Later

**More stack for programs that ask**: a stand-alone program could run its `main` on a thread whose stack
is made to a size given in `snakehead.toml`. 64 MiB of address space would give the dev profile some
28,000 levels of the `match` above.

**A function whose own frame may be larger than what is kept free** (256 KiB: some 350 operators in one function in a dev
build) would write below the stack before its entry test runs. Where `frame_bytes`, an upper bound, says so, the
function first tests the stack with room for the frame (`SNK_LARGE_FRAME`, `snakehead::enter_room`), and its body is a
lambda that is not inlined; a generator's resumption tests the same before it calls its machine. An optimised build asks for an eighth of the
count (and for nothing where that is at most 192 KiB, which every counted entry keeps free and more: `SNK_LARGE_FRAME_DEV`, whose lambda is the
function itself with clang), and no build for more than half of the thread's stack, since the count is far above what most frames take. `tests/corpus/large_frames.py`.
With MSVC nothing keeps the lambda apart: its documentation gives a place for `__declspec(noinline)` and `[[msvc::noinline]]`
before a function's declaration, and none in a lambda. A dev build does not inline; a release build may, and then the
function's prologue takes the frame before the test, as it did.
