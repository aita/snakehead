# The recursion limit: a proposal

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Nothing here is built.** SPEC.md 4.3 marks both the limit of 1000 activations and the rejection of
`sys.setrecursionlimit` as **[Decided]**; this note says why they are so, what they cost a compiler
written in Snakehead, what was measured in December 2026, and proposes a change to decide on.

**In short.** The limit is not a limit of the implementation: it is one field per thread
(`Context::depth_limit`), and the 8 MiB stack holds from 3,500 activations (dev) to over 100,000
(release). What is missing is a guard: nothing notices the native stack running out, which is a
crash. A test of the stack pointer beside the count, tried in a prototype, turned every such crash
into `RecursionError` at no cost that could be measured. With it, `sys.setrecursionlimit` is safe.

## Why 1000

- **CPython's default is 1000**, so a program that relies on it finds the same number. The depth at
  which it raises is a listed difference all the same (8.1 item 3): CPython's count depends on its
  version and on which library code is Python.
- **The count stands in for a stack check.** 4.3 promises native stack for the depth on every target;
  1000 activations fit the smallest stacks the targets give (8 MiB on Linux and, by a link option, on
  Windows). On WebAssembly the browser's stack holds fewer, hence 200 there.
- **The call is rejected** because a higher limit without a check would trade a catchable exception
  for a crash: past the stack there is no exception, no report and no `finally`. The fatal error 4.3
  names for it, "native stack exhaustion", exists as a name (`Fatal::native_stack`); nothing raises it.

## What it costs

A program that walks a tree recursively fails on a tree of some hundreds of levels. In the ported
C++ printer (docs/design/self-hosting.md) a sum of 800 terms and an `elif` chain of 600 raise
`RecursionError`, where the OCaml compiler prints them. Every pass of a compiler is such a walker.
CPython has the same limit, and such programs begin with `sys.setrecursionlimit(...)`.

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

**The prototype** (a copy of the runtime, not committed): one more field in the thread's context, the
lowest address the stack may reach (256 KiB above its end, from `getrlimit` where the program starts),
and in each place that counts the depth

```cpp
if (++c.depth > c.depth_limit || __builtin_frame_address(0) < c.stack_low) [[unlikely]]
```

- With the limit beyond reach, recursions of 300,000 levels of six kinds (the five above, and a key
  function called from `sorted()`) all ended in a `RecursionError` with its report, in dev and in
  release, where without the test they were crashes.
- `fib(35)`, which does nothing but call, took 0.127 to 0.131 s with the test and 0.127 to 0.133 s
  without, the best of five passes in each of five runs: no difference beyond the noise.

## The proposal

1. **A stack check beside the count, whatever the limit** (not a change of what a program sees below
   1000): `RecursionError` when the native stack is nearly used up. It makes 4.3's "the runtime has
   native stack for that depth" hold also on a host's thread with a small stack, where today it is a
   hope.
2. **`sys.setrecursionlimit(n)` and `sys.getrecursionlimit()`**, setting the calling thread's
   `depth_limit`: CPython's errors for `n < 1` (ValueError) and for a limit below the depth in use
   (RecursionError). A constant or computed `n` alike. It becomes a request: the stack check may raise
   sooner, as CPython 3.14's own check of the C stack may. That it may is a sentence for 8.1 item 3.
3. **The default stays 1000** (200 on WebAssembly).
4. **More stack for programs that ask**, later and separately: a stand-alone program could run its
   `main` on a thread whose stack is made to a size given in `snakehead.build`. 64 MiB of address space
   would give the dev profile some 28,000 levels of the `match` above.

What would have to be settled:

- **The lowest address on each target.** Linux: `pthread_getattr_np` for a thread, `getrlimit` for the
  first one (an unlimited stack needs a bound of its own); macOS and Windows have calls for it. A job's
  thread knows its own size. WebAssembly has two stacks, and V8's cannot be read: there the count must
  stay the guard, so `setrecursionlimit` above 200 would be refused or ignored.
- **The margin.** Runtime functions between two counted activations (a sort, a `repr` of a deep list)
  use stack uncounted. 256 KiB held for the six recursions above; the runtime's own recursions
  (`py_eq` of nested lists, the text of nested containers) have to be tested too.
- **Host code** called at the last moment has the margin only.
- **The register VM** has its own frames (1001 of them and 65,536 registers, fixed arrays): the limit
  could only be lowered there, or the arrays made to grow.
- **`@noraise`** does not cover `RecursionError` (decision 4), so nothing changes for it.

The alternative without a change of the specification is what the ported printer does now: programs
nested that deep are refused.
