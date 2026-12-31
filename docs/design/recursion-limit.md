# The recursion limit and the native stack

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-25). Not built: what "Later" says.

SPEC.md 4.3 says
what a program sees; this note says how it is built, why the default is 1000, and what was measured
in December 2026.

**In short.** The limit is one value for the process (`snakehead::depth_limit`); each thread counts its
own depth. Beside the count, the same test compares the stack pointer with the lowest address the
thread's stack may reach, so a limit beyond what the stack holds ends in `RecursionError`, not in a
crash, and `sys.setrecursionlimit` is safe.

## How it is built

- **The test** is `count_in()` (`runtime/include/snakehead/errors.hpp`), in each place that counts the depth:
  `enter()`, `enter_and_poll()`, `resume()` of a generator and `recursion_guard` of generated methods. Every function of a
  program but those that call nothing (below) runs it, so it is short: a thread counts *down* the activations it may still begin
  (`Context::depth_left`, from the limit it last saw, `Context::limit`), which counts and tests in one instruction, and
  compares the stack's address with `Context::stack_low`. On x86-64 with clang and GCC the two are four instructions of
  assembly: C++ compilers write nine, and `__builtin_frame_address` keeps a frame pointer in each function that asks for
  it. Elsewhere the address is the frame's (`__builtin_frame_address`, MSVC's `_AddressOfReturnAddress`), not a local's:
  AddressSanitizer keeps locals in a stack of its own when it looks for uses after a return.
  The assembly is there for what it saves: the same count and compare in C++ (`count_in()`'s other branch) take 10%
  (lcg), 21% (entities), 15% (tiles), 4% (churn) and 2% (pool) more instructions in `bench/host_frames`, and 11% more time
  in tiles, 4% in lcg, 2% in entities.
- **A function that calls nothing** counts nothing and tests nothing (`Effects.leaves`: numbers, strings, fields,
  elements, an object made of its arguments, a built-in exception raised, other such functions called; no other function
  of the program, no host, no loop; a frame of at most 64 KiB by a count of its operations, below, those of the functions
  it calls in it), so it raises no RecursionError and its callers need no test after it for one. No recursion passes
  through it, and its caller keeps 256 KiB of stack free. Why: the count is one word in memory, and two small
  functions inlined into a loop's body (`at()` and the `inside()` it calls, twice a tile in `tiles` of
  `bench/host_frames`) added to it eight times a turn, each addition waiting for the last: 10% of the time at as many
  instructions. The alternative, a test of the limit that writes no count, brought the time back and kept the depth
  exact; counting nothing takes 4 to 9% more of the instructions away, for one activation more at the limit.
- **The count of a frame** (`Effects.frame_bytes`): 640 bytes for each operation and three times its value's size. Without
  optimisation the locals of every runtime function inlined into the body stay in its frame. Measured with 20 of each
  in a function, bytes for one, clang 18 (GCC 13): `xs[i] += k` 624 (184), `k ** k` 557 (172), `xs[i] = k` 304 (80),
  `k // k` 256 (56), `k + k` 176 (56), `xs[i]` 176 (49), an object of two fields 192 (72), a field read 16 (0). MSVC was not
  measured. So a function of some hundred operations counts its depth again, and one that passes has 192 KiB of the
  256 KiB left at least by the count.
- **A limit set while other threads run**: `sys.setrecursionlimit` writes the process's limit and then, in every other
  thread that has run script code, the highest address as `stack_low`. That thread's next count fails, looks again
  (`detail::count_slow()`), follows the new limit and puts its `stack_low` back. So the fast test reads nothing shared.
- **`stack_low`** is set at each host entry (`detail::enter_stack()`) from bounds looked up once for each thread:
  `pthread_getattr_np` on Linux; the first thread's from where the program's name lies on it (`AT_EXECFN`) and `getrlimit` (256 MiB where it is
  unlimited), `pthread_get_stackaddr_np` on macOS, `GetCurrentThreadStackLimits` on Windows. 256 KiB above the end stay
  free, a quarter of the stack where that is less: for what the runtime calls between two tests, the
  raise and its traceback, and host functions. The entry puts back what it found.
- **A stack the host made.** An entry whose address is outside the known bounds sets `stack_low` to 0: only
  the depth is tested. `snakehead_set_stack(low, size)` (`host.h`) gives the bounds; the host calls it after each
  switch.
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

- **CPython's default is 1000**, so a program that relies on it finds the same number. The depth at
  which it raises is a listed difference all the same (8.1 item 3): CPython's count depends on its
  version and on which library code is Python.
- **The count stood in for a stack check.** 4.3 promises native stack for a depth of 1000 on every target;
  1000 activations fit the smallest stacks the targets give (8 MiB on Linux and, by a link option, on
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

**The test's cost.** `fib(35)`, which does nothing but call, in the release profile: the best four of twelve
runs took 0.136 to 0.148 s with the test and 0.137 to 0.148 s without: no difference beyond the noise. That did not hold for the loads of
`bench/host_frames`, whose functions are small: the test as first written (a shared atomic limit, a frame address, a count
upwards) took 2.9% to 11.8% more instructions in four of the five. As it is now they take 0.5% to 4.7% fewer than
before there was a stack test; tiles takes 9% more time all the same, as the assembly keeps the compiler from
merging the counts of calls inlined into one another.

**What is tested.** `tests/runtime/stack_limit.cpp`: a limit of 2,000,000,000 with an endless recursion on the first
thread, on a thread of 512 KiB and on a stack of 512 KiB the host made, also with AddressSanitizer.
`tests/cases/recursion_limit_deep.py`: recursions of 1,050 levels after a higher limit (1,500 were
too many for 8 MiB with MSVC in the dev profile: `RecursionError`, as it should be).

## Later

**More stack for programs that ask**: a stand-alone program could run its `main` on a thread whose stack
is made to a size given in `snakehead.build`. 64 MiB of address space would give the dev profile some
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
