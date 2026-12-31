# Coroutines that stop beneath calls: experiments

What [docs/design/coroutines.md](../../docs/design/coroutines.md) measured. Nothing here is part of the compiler or the runtime, and no test runs it.
x86-64 Linux. `$SNK` is the compiler (`_build/default/compiler/ocaml/src/cli/main.exe`).

| | |
|---|---|
| `cpp/co.hpp`, `cpp/stackful.py` | a stack for each coroutine, as a host over the runtime as it is |
| `cpp/less/` | no stack: a stop unwinds by the test that stands behind every call. Three functions by hand, beside generators |
| `vm/frames.patch`, `vm/deep.py`, `vm/calls.py`, `vm/memory.py` | the register VM keeps all frames above a coroutine's own (for `4a2f323a`) |
| `vm/mir.patch` | with it, the VM that has MIR's JIT (for `506d55f8`, `claude/05-mir-objects`; after `frames.patch`) |
| `mir/stops.py`, `mir/fuzz.py`, `mir/measure.py` | the same without a stack as a pass of MIR; random programs with and without stops; beside asyncify and JSPI |
| `mir/wasmfx.wat`, `mir/wasmfx.cjs` | WebAssembly's own stack switching, in Chromium |
| `tasklets/tasklets.py`, `program.py` | Stackless Python's tasklets and channels, over the C++ path (`cpp/coro.py`) and the patched VM (`vm/coro.py`); PyPy's own to compare with (`pypy/`) |
| `tasklets/shared.py`, `gone.py` | a state machine in a tasklet, functions out of a table, a stop within a `try`; blocked ones that are dropped |
| `tasklets/calls.py` | a stop beneath 32 sorts of call in code without hints. With `SNAKEHEAD_CLANG_FLAGS=-DSNAKEHEAD_GC_CONSERVATIVE` a coroutine of the C++ path stops beneath C++ too |
| `others.py` | greenlet, Lua, LuaJIT |

```bash
cd cpp && $SNK build stackful.py --release && build/*/stackful.exe           # what is right, then times
build/*/stackful.exe 20 10000                                                # memory: depth, how many
cd less && $SNK build work.py --release && build/*/work.exe
for k in walk walk-heap walk-stackless walk-generators fib fib-stackless fib-generators; do LESS_ONLY=$k build/*/work.exe; done

git worktree add --detach /tmp/vm 4a2f323a && cd /tmp/vm && git apply .../vm/frames.patch
python runtime/vm/build.py -o /tmp/vmb                                       # --gc-stress: a collection at each safe point
$SNK vm .../vm/deep.py -o deep.shbc && /tmp/vmb/shvm deep.shbc

cd tasklets && cp program.py cpp/main.py && (cd cpp && $SNK build main.py --release) && cpp/build/*/main.exe   # `times`: how fast
SNAKEHEADPATH=vm:. $SNK vm program.py -o p.shbc && /tmp/vmb/shvm p.shbc
PYTHONPATH=pypy PYTHONSAFEPATH=1 pypy3 program.py

cd mir && python3.14 fuzz.py 0:100
python3.14 measure.py WASM_OPT NODE                                          # npm i binaryen; Node 24 has JSPI
```

The stress mode of the C++ path: `SNAKEHEAD_CLANG_FLAGS="-DSNAKEHEAD_GC_STRESS -ftrivial-auto-var-init=pattern -DSNAKEHEAD_GC_POISON=1"`, with
fewer rounds in `churn`.
