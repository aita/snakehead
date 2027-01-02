# Microcontrollers: FreeRTOS, a mini collector and a register VM

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). Not built: a JIT through the C++ compiler and unchecked
indexing (section 7), and a compiler on the device (section 1).
The Pico's build has not run on the board yet (section 10, point 4).

This note covers running Snakehead programs on a microcontroller. The first target is the RP2040
(Raspberry Pi Pico: two Cortex-M0+ cores, 264 KiB of SRAM, 2 MiB of flash run in place). The plan
has three parts:

- **The C++ runtime on FreeRTOS.** The same runtime as on a desktop, built for a 32-bit core with
  no OS of its own.
- **A mini collector.** It is a second implementation of `snakehead::gc`'s API (`gc.hpp`), small
  enough for that RAM. Its roots are precise at a safe point of compiled code and conservative
  elsewhere (section 2).
- **A register VM.** It runs bytecode that the OCaml compiler emits. It serves a tethered REPL
  and runs programs, dynamic code included.

Built so far (section 9 has the measurements):

- The mini collector.
- The runtime port: `os.hpp`, plus the `SNAKEHEAD_MCU` guards in `jobs.cpp`, `interrupt.cpp` and
  `ffi.cpp`.
- The FreeRTOS glue, and two boards: QEMU's `mps2-an385` (Cortex-M3) and FreeRTOS's POSIX
  simulator.
- `snakehead run --config 'build.gc="mini"'`.
- The register VM (`runtime/vm`), its bytecode backend in the OCaml compiler (`compiler/ocaml/src/vm`,
  `snakehead build --vm`), and the tethered REPL (`snakehead repl`). The VM runs on desktops (`shvm`), on
  QEMU's Cortex-M3 under FreeRTOS with the REPL on the serial line, and builds for the Pico.
- The Pico (RP2040) build: `runtime/mcu/boards/pico`, for the VM's REPL or a compiled program.

Sections 3 to 8 are the design. Section 9.2 says where the first prototype differed from it, and the
later parts of section 9 what came since. `runtime/vm/opcodes.def` has the instructions as they are.

## 1. Decisions taken

| Question | Decision |
|---|---|
| Ahead-of-time C++ or a VM? | Both, sharing one heap and one runtime. The VM comes first, because a REPL and dynamic typing need code that arrives at run time. The C++ path stays for code that has to be fast. |
| Share the C++ runtime? | Yes. The VM is C++. Its values are the runtime's (`snakehead::Any`, `Str`, `List`, `Dict`, formatting, exceptions). The collector is selected by a build flag behind the same `gc.hpp`. |
| Which compiler front end? | The OCaml compiler, for the experiments. The compiler and the VM are self-hosted later. |
| The REPL | Tethered at first: the host compiles each chunk and the device runs it. The device keeps the globals. An on-device compiler comes later. |
| Dynamic typing | Built, opt-in per file (section 9.8). |
| Microcontroller VM and desktop VM | One VM. Section 6 lists what differs by build. |

## 2. The mini collector (built)

Source files: `runtime/include/snakehead/gc/mini.hpp`, `runtime/src/gc/mini.cpp`, and
`runtime/src/gc/mini_host_malloc.inc` (desktops only). Build with
`-DSNAKEHEAD_GC_MINI`, or `snakehead run --config 'build.gc="mini"'`. That build compiles `mini.cpp` instead of
`gc.cpp`.

### Layout

- **An arena** is a range in 8-byte granules, with four bitmaps (start, allocated, marked and
  "shifted") and its own mark stack. `SNAKEHEAD_GC_MINI_ARENA` sets the first arena's size; the
  default is 128 KiB on a 32-bit target and 8 MiB on a 64-bit one. A board can give the arena
  itself with `set_arena`.
- **A large-object arena** (optional) takes every allocation of `SNAKEHEAD_GC_MINI_LARGE` bytes or
  more (default 4096). Its blocks never move: a compaction slides only the small ones, so a big
  integer or a list's buffer that is live does not stand where the small blocks would close up,
  and the large blocks do not have to fit between pinned small ones. A board gives it with
  `set_large_arena`, or `SNAKEHEAD_GC_MINI_LARGE_ARENA` bytes of static memory. CPython (`malloc`
  past 512 bytes), Go (a span of its own past 32 KiB), .NET (the large object heap) and V8 (the
  large object space) do the same, by size; MicroPython has one heap and no such space.
- **More arenas when full** (optional). When an allocation finds no block even after a
  collection that compacts, the port's `more` hook may give another arena: as large as the
  arenas of its kind so far, so that the room doubles, up to 16 arenas (where it has no more so
  much, it is asked for half, and half again, down to what the allocation needs). On a desktop it is
  pages from the system (`mmap`, `VirtualAlloc`) unless `SNAKEHEAD_GC_MINI_NO_GROW`, and comes already when a
  collection leaves less than an eighth of the small objects' arenas free, before any compaction; a board has none unless its port sets it (on
  FreeRTOS, the heap's `pvPortMalloc` with the malloc-failed hook in mind). MicroPython's ESP32
  port grows its heap from the system's in the same way (a split heap).
- **An allocation** takes from an arena of its kind first (large or not), then from the others,
  before it fails.
- **Measured** (`tests/corpus_test.py --gc-mini`, clang, 64-bit host):
  - The corpus in 256 KiB gives CPython's output as before, and also split into 192 KiB and a
    64 KiB large-object arena. The four programs that needed more then (`MINI_ARENA_NEEDS` has
    five now) need it still.
  - With `--gc-mini-grow` all four run in arenas the system gives, with CPython's output.
  - The large-object arena does not lower what those four need. `int_divide_big` runs out of
    1 MiB whether it is one arena or split 768 + 256, 512 + 512 or 384 + 384 KiB: its big
    integers are of many sizes, and the large arena, which never moves them, fragments in turn.
    `int_big` runs out of 320 KiB split any way: one 64 KiB list buffer finds room in no arena.
    The large arena helps where small objects pin the arena between large ones; it is not on by
    default, and a board that wants it gives it.
- **Free lists** are segregated: one per exact size up to 16 granules, then a first-fit list for
  larger blocks.
- **The sweep** joins adjacent free and dead blocks into one block, read from the marks a word of
  the bitmap at a time: its time is the arena's size, not how much died in it.

### Marking

- **At a safe point, precise roots.** Most collections are asked for at a safe point of compiled code, where
  every reference is in the shadow stack's frames, a root tracer or a `Root` (the precise collector's own
  condition). Such a collection scans no word (`mini::set_roots_known`), so an int that looks like an address
  keeps nothing, and the stack is not read.
- **Conservative roots elsewhere.** A collection inside an allocation that finds no block, one that compacts, one in a host's
  entry, the VM's, and every one under a port with other tasks scans:
  - data and bss;
  - the C heap, only as far as it is used;
  - every task's stack (on FreeRTOS they lie in its heap, inside bss);
  - the registers, spilled with `__builtin_unwind_init` and `setjmp`.

  A word is a pointer if it falls inside an arena on an allocated block. The start bitmap finds a
  block from an interior pointer. The arenas, and the collector's own record of them, are left
  out of the scan: the record holds the lowest arena's start, which would pin its first block.
- **Its own tables are invisible to the scan.** The tables of finalizable, rescanned and kept
  objects store each pointer bitwise-complemented, so the scan does not find them there.
- **The mark stack** is bounded. When it overflows, the collector rescans the arena for marked
  objects whose children are unmarked.
- **Objects are still traced precisely.** An object's fields are traced through its `Type`
  (`Tracer::slot` and `Tracer::other`). Only the roots may be conservative.

### How it differs from the precise collector's contract

- **It can collect inside an allocation.** `mini_allocate` collects and retries when the arena is
  full. That relaxes the precise collector's rule that allocation never collects. It is safe here
  because every root is found by scanning.
- **No idle points are needed.** `Root`, root tracers and `unrooted_frames` are still accepted, so
  code written for the precise collector builds unchanged. Registered roots are marked as well.
- **Objects can move.** When an allocation finds no block large enough, the arena compacts: an
  object that only precise traces reach slides down, and one a conservative root points at stays
  where it is ([moving_gc.md](moving_gc.md); open point 11). `before_move` is the hook a move calls.
- **Jobs run at once on the caller's thread.** This build has one heap and cannot stop another
  thread, so `SNAKEHEAD_JOBS_INLINE` in `jobs.cpp` runs every job as Emscripten does. On a
  microcontroller, jobs are not built at all.
- **There is one heap.** `current` is not thread-local. `seal_heap` and `adopt_heap` are no-ops.

### When it collects, and stopping the world

- **Trigger.** `collect_step` collects once the bytes allocated since the last collection reach
  the larger of a quarter of the arenas and the live size.
- **Port hooks.** A port (`mini::Port`) gives:
  - `lock`/`unlock`, around allocation;
  - `stop_world`/`start_world`, around a collection;
  - `add_ranges`, the root ranges;
  - `micros`, a clock to time pauses;
  - `more`, another arena when the ones there are are full (above).

  On FreeRTOS:
  - `lock`/`unlock` take a recursive mutex;
  - `stop_world`/`start_world` are `vTaskSuspendAll`/`xTaskResumeAll`;
  - `add_ranges` is the board's `snakehead_board_ranges`.

### Limits

- **One core at a time.** `vTaskSuspendAll` stops the other tasks on this core only. On the RP2040
  SMP port, all the tasks that touch the heap are pinned to one core. The other core runs only
  code that does not allocate (drivers, DMA).
- **Other tasks' registers.** The scan reads a suspended task's registers from its stack, where
  FreeRTOS saved them when it switched tasks. The POSIX simulator is the exception: there a blocked
  thread's callee-saved registers may still be held by the kernel. With more than one program task
  in the simulator, a pointer that is only in such a register can be missed. Today a program runs
  in one task.
- **False retention.** Any word that looks like a pointer keeps a block alive. With a 128 KiB arena
  in a 264 KiB RAM, a stray integer that happens to equal an arena address is rare but possible.

## 3. Bytecode

### 3.1 Instruction format

Instructions are fixed 32-bit words, in two forms:

```
 31      24 23      16 15       8 7        0
+----------+----------+----------+----------+
|    C     |    B     |    A     |    op    |   op A B C    (three register or constant operands)
+----------+----------+----------+----------+
|        Bx (16 bits) |    A     |    op    |   op A Bx     (a constant, global or jump offset)
+---------------------+----------+----------+
```

- Up to 256 registers per frame. A body of more than 150 variables shares them: those of blocks apart, each bound before it is
  read, take the same ones (`Vmgen.shared_places`).
- Dispatch is a computed goto (`&&label`).
- The opcode decides how its operands are read; there is no per-operand tag.

### 3.2 Opcode families

| Family | Examples | Notes |
|---|---|---|
| Moves and constants | `MOV`, `LOADK`, `LOADI` (small int in Bx), `LOADB`, `LOADNIL` | |
| int | `ADDI SUBI MULI FDIVI MODI ... LTI LEI EQI` | `snakehead::Int`'s semantics: arbitrary precision since Snakehead 0.2 (SPEC.md 3.3; section 5) |
| float | `ADDF SUBF MULF DIVF ... LTF`, `I2F`, `F2I` | IEEE double |
| Fixed widths | none of their own: the native `fixed.op` (section 9.9) | the result is narrowed after each operation |
| Objects | `NEW`, `GETF A B idx`, `SETF` | a field *index*, not a byte offset (section 6) |
| Containers | `LGETI`, `LSETI`, `LAPPENDI` and those of the other kinds (section 9.3), `LLEN`, `DGET`, `DSET` | |
| Control flow | `JMP`, `JT`, `JF`, fused `JFLTI A B off` and its like, `FORLT` (section 9.6), `LOOP` (section 7) | |
| Calls | `CALL`, `CALLV` (by the vtable), `CALLF` (a function value), `RET`, `CALLN` (native) | |
| Dynamic values | `BOX`, `UNBOX`, `ANYIS`, `DYN`, `DYN2`, `DYNTO` over `Any` | sections 4.4 and 9.8 |

`CALLN` calls a native thunk `void (*)(Slot *args, Slot *ret)`. The image names the thunk, and the
loader resolves the name when it loads the image. Through these thunks the VM reaches the runtime's
builtins and the C++ code compiled ahead of time.

### 3.3 The image

- **Position independent.** Every reference inside the image is a u32 offset, so one image runs
  from flash (in place, XIP) or from RAM.
- **Contents:** a header, the function table, the code, a constant pool, a table of native names, a
  table of global names, exception handler tables, the debug information (line table, register
  types), and the mode of each module by its name (image version 39).
- **Constants.** Strings and other heap constants are built in RAM the first time they are used,
  then cached in a per-image table. The image itself stays read-only.
- **Exceptions.** Each function has a table of handlers, each covering a pc range. A raise sets the
  runtime's pending exception, as compiled code does. The VM then unwinds to the innermost handler
  whose range contains the pc. A handler with the register 0xffff (image version 36) is of a clause that cannot tell
  whether there is an exception: an instruction that fails under it goes there and makes none ([exceptions.md](exceptions.md)).

## 4. Registers

### 4.1 Each register is an 8-byte slot with no tag

```cpp
union Slot {
    std::int64_t i;     // int and bool (Int's word, section 5), the fixed-width integers
    double       f;     // float
    Object      *p;     // any heap reference (str, list, an instance, None as nullptr ...)
};
```

A register holds raw bits only: no type tag, and no type check when it is read. The instruction
says how to read them. `ADDI` reads `.i`, `ADDF` reads `.f`, and `GETF` reads `.p`. This works
because the compiler knows every register's type, the same way a CPU's `add` and `fadd` read their
registers differently.

Example: `def f(n: int, x: float) -> float: return x * (n + 1)` becomes

```
; r0 = n (int)   r1 = x (float)
LOADI  r3, 1           ; r3.i = 1
ADDI   r2, r0, r3      ; r2.i = r0.i + r3.i
I2F    r2, r2          ; r2.f = (double) r2.i        (r2 now holds a float; same slot, new type)
MULF   r2, r1, r2      ; r2.f = r1.f * r2.f
RET    r2
```

The interpreter never asks what a register holds. Types are needed in only three places:

1. **The collector.** It reads a variable's register by the variable's type (section 4.2, and
   open point 11's stage 4): an int as its word, a reference as an edge a compaction may update,
   an Any as a NaN-box. Temporaries are scanned conservatively: one that looks like an arena
   address keeps a block alive by mistake and pins it.
2. **The boundary with dynamic code.** `BOX` turns a typed slot into an `Any`, and `UNBOX`
   checks and turns it back.
3. **Debugging and tracebacks.** The function's register-type table says how to print a
   register.

### 4.2 Typed registers in the style of C#'s CIL: declared types, one register file

In CIL each local and argument has a declared type (the method's local signature), and the
verifier checks every instruction against it. We do the same:

- **The table is required.** The per-function register-type table is part of the function, not
  only debug information.
- **The loader verifies.** For example, `ADDF` must not read a register declared `int`. Bytecode
  sent by a REPL over the wire therefore cannot break the VM.
- **One type per register in a function.** The compiler does not reuse a register for another
  type. For that to work, the `I2F` example above writes a fresh `float` register instead of
  reusing `r2`.
- **Exact roots become possible.** Only `ref`-typed registers would need scanning.

We do **not** split the registers physically into separate banks for ints, floats and references:

- `Any` is a tag and a payload that need to be next to each other.
- Calls would have to pass arguments in several banks, and frames and unwinding would have to
  track each bank.
- A JIT allocates machine registers by itself in any case; the CLR JIT ignores IL's local layout
  too.
- The cost of one file is RAM: a reference takes 8 bytes on a 32-bit core instead of 4. With at
  most 512 slots per task, that is no more than 2 KiB.

### 4.3 Register file size

- **On the RP2040:** each task has one register file of 512 slots (4 KiB). A call's frame is a
  window into it: the callee's `r0` is the caller's first argument register, as in Lua.
- **Overflow:** a call that does not fit raises `RecursionError`, as the C++ path's depth limit
  does (SPEC.md 4.3).
- **On a desktop:** the file is fixed too, at 2,097,152 slots (`SNAKEHEAD_VM_REGISTERS`).

### 4.4 Dynamic values

- **An `Any` is one word** (revised from two slots, section 9.7): NaN-boxed so that pointers stay
  as they are, as JavaScriptCore boxes its values. None (0) and an object's address are the word
  itself, as in typed registers; False and True are 6 and 7; an int of 48 bits has 0xFFFF in its
  top 16 bits (a larger one is boxed); every other word is a float, its bits plus 2**49.
- **Typed code pays nothing until it meets an `Any`.** `BOX` makes one from a typed register;
  `ANYIS` tests it (isinstance); `UNBOX` checks its type and reads it back, or raises
  `TypeError`.
- **Dynamic code's operations** (`a + b`, `a.x`, `a.m()` on an `Any`) are one opcode, `DYN`,
  which calls the shared runtime's dynamic operations on the runtime's 16-byte `snakehead::Any`
  (the VM converts at the call) and does what the VM's own values do (section 9.8).
- **A union is an `Any` too** (`int | None`, `int | str`, section 9.10): each member is boxed
  as dynamic code boxes it, so None, an int and a float stay apart with no tag of their own.
  Making one is `BOX`, reading a member the narrowing made sure of is `UNBOX`, and
  `isinstance` is `ANYIS`; a union of some of the members is the same word.

### 4.5 NaN-boxing: for `Any`, not for typed registers

- **Not for typed registers.** An `int` must hold the full 64-bit range, and a NaN box has at most
  about 51 bits of payload. Typed registers also need no tag in the first place.
- **For `Any`.** NaN-boxing makes an `Any` 8 bytes instead of 16, which saves RAM in dynamic
  containers and the register file. It is what the VM has (below).
- **The costs:**
  - `int` would need a separate boxed form outside about ±2**50;
  - on a 64-bit host, the conservative scan would have to strip the box bits before looking a word
    up.
- **Decided for the VM** (section 9.7): pointer-favouring NaN-boxing, which keeps pointers raw, so
  the conservative scan needs no change; ints of 48 bits inline, larger ones boxed. The C++ path
  keeps its 16-byte box (open point 1).

## 5. int64 and double

- **int.** Same semantics as the C++ path: `snakehead::Int`, of arbitrary precision since
  Snakehead 0.2 (SPEC.md 3.3).
  - An int register holds `Int`'s own word: a small int is its value times 2 (bit 0 clear, 63
    bits), a big int is the address of its digits plus 1. A bool is the word of 0 or 1.
  - The VM's integer opcodes call `Int`'s own operations, so the two paths agree bit for bit. A
    small result costs one test more than the old 64-bit add; a result past 63 bits allocates a
    big int.
  - The collector follows a big int through `Tracer::tagged_edge` (docs/design/moving_gc.md
    §4.2a): an int register, an int field, a `list[int]` element, a dict's int value and an
    `IntBox` are all traced so, and moved when the arena compacts.
  - The word is the only change: the bytecode, the images and the opcodes are as before.
  - `int = 64`, `32` and `native` are of programs compiled to C++: with the VM they
    are an error.
  - On a Cortex-M0+, a 64-bit add is two instructions; multiply and divide are library calls
    (`__aeabi_lmul`, `__aeabi_ldivmod`). The big-int code adds about 23 KB of text on the Pico.
  - Dynamic code (the REPL, `Any`) uses the same `Int`: `2 ** 100` at the REPL on the device
    prints what CPython prints.
- **float.** IEEE double, compiled with `-ffp-contract=off` so that no fused multiply-add changes
  a result.
  - The RP2040 has no FPU. pico-sdk replaces the soft-float routines with the ones in its boot ROM,
    which are fast and correctly rounded.
  - Formatting and parsing are the runtime's own (`repr` and `float()` agree with CPython).
- **Fixed widths** (`i8` … `u32`, `f32`). The register stays a 64-bit or double slot. The
  native `fixed.op` narrows the result after each operation, which keeps the number of opcodes small.

## 6. One VM for microcontrollers and desktops; one bytecode for every target

The bytecode is the same everywhere, so the same image runs on a desktop, in the simulator and on
the Pico. Nothing in it depends on the target:

- **Field operands.** `GETF`/`SETF` name a field by its index, because byte offsets differ between
  32-bit and 64-bit pointers. The VM turns an index into an offset through the class's `Type`.
- **Slots** are 8 bytes everywhere. On a 32-bit core a pointer takes the low half.
- **Natives** are named, and resolved when the image is loaded. A name the target does not have is
  a load error.
- **Byte order** is fixed little-endian.
- **Target facts** (pointer width, whether there is an FPU, the register file limit) are not in the
  image: its header has the format's version alone.

Instructions in flash cannot be rewritten. So quickening (rewriting an instruction into one for
what it met, as CPython 3.11 does) applies only to an image whose code is in RAM. Whether the
image is read in place or copied into RAM, whether it is quickened, whether the VM keeps caches
at all and whether its dispatch loop runs from SRAM are build options (runtime/vm/profiles.py,
docs/build.md), with three profiles:

| profile | image | quicken | caches | hot paths in SRAM |
|---|---|---|---|---|
| `desktop` (shvm's default) | copied into RAM | on | on | (nothing to do) |
| `mcu` (a board's default) | read in place, from flash | off | off | on |
| `mcu-fast` | copied into RAM | on | off | on |

An option given overrides its profile's (`--caches on`), and a project file chooses them with
`preset = "mcu"` in `[vm]`. `--quicken on` needs `--image ram`. The
bytecode an image holds is the same in every profile; a quickened instruction (`QDYN`) exists
only in RAM, and the loader refuses an image that holds one. `--hot-sram` puts the dispatch
loop and its helpers in a section `.time_critical.shvm`, which pico-sdk's linker script (and
qemu-mps2's `link.ld`) place in RAM: 24 KiB of the RP2040's 264 KiB, out of the way of the
16 KiB XIP cache, which the rest of the runtime's code shares. Its cost is that RAM, and a
veneer on each call from it to code in flash.

The VM's source is also shared. The interpreter, the loader and the runtime are one code base.
What differs is chosen at build time:

| | Desktop | Microcontroller |
|---|---|---|
| Collector | the mini collector | the mini collector |
| Locks and threads | `std::mutex`, pthreads | FreeRTOS (`os.hpp` hooks, `snakehead_freertos.cpp`) |
| The image | loaded into RAM | in place from flash, or copied into RAM (`--image`) |
| Floating point | hardware | the boot ROM's routines |

## 7. What changes from Lua's VM, and JIT

### Changes from Lua 5.x

Lua has the register window, the 32-bit instruction words and fused compare-and-jump. We keep those
and change these:

- **Typed opcodes.** Lua's `ADD` checks the tags of both operands every time; `ADDI` and `ADDF`
  check nothing.
- **Untagged registers.** A slot is 8 bytes; Lua's `TValue` is 16 with its tag.
- **Unchecked indexing** where the compiler proves the bounds: not built, each index is tested.
- **Objects with fixed layouts.** A field is read at a known index, not looked up in a hash table.
- **Natives without a separate stack.** `CALLN` calls C++ functions on the register file directly,
  without Lua's C API stack.
- **Read-only images in flash.** Lua builds its prototypes in RAM.
- **Quickening for the dynamic opcodes,** in the style of CPython 3.11, where the code is in RAM
  (section 6, section 9.8 "Caches and quickening").

### JIT

No tracing JIT for now. A trace recorder, its traces and their side exits need tens of KiB of RAM,
and the RP2040 has 264 KiB in all. Typed opcodes already do most of what a JIT would gain on typed
code.

What the bytecode has for a JIT:

- **`LOOP` at each loop header** keeps a counter, the place where hot code is noticed.
- **Frames are plain register windows,** so a side exit can rebuild an interpreter frame.
- **Type feedback** for dynamic opcodes is collected in their cache slots.

A baseline JIT by copy-and-patch, for desktops, is built on this bytecode as an option, for x86-64 Linux and arm64 Linux and macOS: [jit.md](jit.md)
has how it works and what it measured. It is decided to be on by default in 0.4.

### One bytecode for the interpreter and a JIT

- **A JIT reads the interpreter's bytecode** together with its side tables. The baseline JIT uses the register
  types and has inline caches of its own; the interpreter's caches and type feedback are there for a later one.
- **An SSA IR**, which the baseline JIT does not have, would be built in memory and never stored.
- **Deoptimization stays simple.** Returning to the interpreter lands at the same pc with the same
  register layout, so no translation table is needed. LuaJIT also uses one bytecode for its
  interpreter and its trace recorder.
- **Quickened opcodes** are variants of the base opcodes, with the same width and meaning, and a JIT
  reads them too.
- **Shared slow paths.** Each opcode's slow path (a failed type check, the `Any` operation, a raise)
  is one C++ function. The interpreter and JIT code both call it, so the two cannot disagree.
- **Where a JIT would run.** A method JIT is more likely than tracing on the RP2350 (520 KiB of RAM,
  Cortex-M33 with an FPU). On a desktop, the ahead-of-time C++ path fills that role, and the
  JIT below would run code that arrives at run time through it.

### A JIT through the C++ compiler

Proposed, for desktops and hosts. No release plans it: the JIT that SPEC.md 10 plans is that of
[jit.md](jit.md).

A second JIT mode, beside the method JIT above: hot code of the VM compiled by the C++ path and a
C++ compiler on the machine, as Ruby's MJIT compiled C, with no code generator of its own (no
LLVM, as 5.3 T5 of SPEC.md keeps generated code C++). Where it runs: a desktop shvm, the REPL's
host, a host that embeds the VM, wherever clang or GCC is installed; never on a microcontroller.

- **What is compiled.** A function (or a module's body) whose `LOOP` counter or call count
  passes a threshold, from its **source**, not its bytecode: the image keeps each function's
  typed HIR, or the host keeps the chunk's source, as the REPL does. The C++ path's own
  lowering and emitter make the C++ (dynamic code through the C++ path of 9.8), so the JIT's
  code means what ahead-of-time code means and needs no tests of its own beyond the corpus run
  through it.
- **How it joins the VM.** As the host glue of 9.13 does: the compiled function is a native
  `void (*)(Slot* args, Slot* ret)` with the same conversions between words and C++ values
  (`vm_host.hpp`), built into a shared library, loaded with `dlopen`, and patched into the
  function's entry, so that a `CALL` to it becomes a `CALLN`. The objects are the same objects
  (one runtime, one heap: section 6), so nothing is copied across.
- **When.** Compiling takes from a tenth of a second to seconds, so it runs on a thread of its
  own while the interpreter goes on; the next call takes the compiled code. A cache keyed as
  the build cache's (the source, the headers, the compiler and its flags) keeps the libraries
  between runs, so a program's second run starts compiled.
- **What stays the interpreter's.** A frame already running (no on-stack replacement: the next
  call enters the compiled code), a generator suspended in the interpreter, and a function
  whose source changed (the REPL redefines it: its entry goes back to the bytecode and the
  library is dropped once no frame runs it). A failed compile leaves the function interpreted
  and says why once.
- **Type feedback.** Dynamic code's cache slots tell which types a call sees; the C++ made from
  them would be specialized with a guard that returns to the interpreter's code at the call when
  it fails, as the method JIT's side exits do. Later than the first form, which compiles the
  typed code alone.
- **Open:** the threshold and how it is measured; whether the compiler is found on PATH or named
  by the host; a library per function or per batch (fewer `dlopen`s, one compile for several
  functions); whether a release build may ship with it.

## 8. The REPL (tethered)

As built ([repl.md](repl.md) has the details): `snakehead repl [FILE [-- ARGS]] [--device CMD] [--typed]`.
What is typed is dynamic code (section 9.8: `x = 5` then `x = "s"` is fine), unless `--typed`. The host's
side is `compiler/ocaml/src/cli/repl.ml`. It keeps the definitions typed so far (`def`, `class`, imports,
annotated variables) as syntax trees and, of the statements that ran, the names of their variables.
Each chunk is checked against those and compiled to an image of only what the device does not have:
the chunk's own code, the modules it is the first to import, and the instances of generics it is
the first to use.

A name bound again leaves two definitions on the device, since objects of the first class or values
made of the first function may live on. The second has a name of its own there (`mod.f$2`), and the
host compiles again each earlier definition that mentions `f`, under the link it has. When an image
has a function that an earlier image defined under the same link, the loader puts it in that one's
place (`relink` in vm.cpp): in the earlier images' references, the classes' method tables, the
caches, and the function values, which a collection finds. A refused image leaves nothing behind.

The device is any command that speaks the
protocol on its stdin and stdout: `shvm --repl` by default, QEMU with the board's serial line on
stdio, or a serial port through `socat`. The design as first written:

- **The host side.** `snakehead repl --device PORT` compiles each chunk on the host, with the
  OCaml compiler, into a small image.
- **The wire.** Images go over the USB serial port to the device.
- **The device side.**
  - Loads each image into RAM.
  - Resolves its global names against a table from names to slots that lives for the session.
  - Runs the image and prints the value of an expression.
- **Earlier chunks' state.** The host keeps the types of the earlier chunks' globals, so a later
  chunk compiles against them.
- **Later.** An on-device compiler, after self-hosting.

## 9. What is built, and measurements

### 9.1 The runtime and the collector

**The runtime on a 32-bit core.** Every `runtime/src/*.cpp` builds for `-mcpu=cortex-m0plus`
(arm-none-eabi-gcc 13.2) with `-DSNAKEHEAD_MCU -DSNAKEHEAD_GC_MINI`. The changes:

- **`os.hpp`**: `snakehead::os::mutex`. With `SNAKEHEAD_MCU` it uses hooks that FreeRTOS gives;
  otherwise it is `std::mutex`.
- **`Int`** takes `long`, because `int32_t` is `long` on arm-none-eabi.
- **No lock-free check.** The `is_always_lock_free` assertion is left out on the M0+, which has no
  64-bit atomics.
- **Jobs** (threads) are not built.
- **Signals and dynamic loading** are treated as on Emscripten: none.

**Boards.** In `runtime/mcu/`:

- `boards/qemu-mps2`: QEMU's mps2-an385 (Cortex-M3). With `cpu = "cortex-m0plus"`, everything is
  built for ARMv6-M, the RP2040's instruction set, which the M3 runs too, with FreeRTOS's CM0 port
  (section 9.14).
- `boards/posix`: FreeRTOS on Linux threads.

`runtime/mcu/build.py PROGRAM.py --board B --run` compiles the program with `snakehead emit cpp`, builds
the runtime, the collector, FreeRTOS and the board, links them and runs the result. The program's
`main` runs in a FreeRTOS task.

| Check | Result |
|---|---|
| `hello.py` (fib, str churn, dict, f-string), QEMU mps2 | right output. text 250,720 B, data 640 B, bss 183,392 B (of which arena 128 KiB, FreeRTOS heap 48 KiB) |
| `churn.py` (300 rounds of 500-node lists, joins, dicts; 6 lists kept), QEMU, arena 128 KiB / 160 KiB | out of memory: the arena fragments (below) |
| same, arena 184 KiB (bss 240,736 B) | right output (`37566500 6 748500`, as CPython) |
| both, POSIX simulator, arena 256 KiB | right output |
| `churn.py`, Linux host, 256 KiB arena | right output, 127 collections, pauses 107–189 µs |
| `snakehead run --config 'build.gc="mini"'` (8 MiB arena) | right output |

**The corpus** (`tests/corpus_test.py`, clang, header form) was run twice: once with
`SNAKEHEAD_CLANG_FLAGS="-DSNAKEHEAD_GC_MINI -DSNAKEHEAD_GC_MINI_ARENA=524288"` (a 512 KiB arena),
and once with the default collector for comparison.

- **The default collector** matches CPython in 398 programs. The 8 others differ there before any
  of this work: `shadow_math` (this machine's CPython) and seven host programs rejected in the
  module form.
- **The mini collector** matches CPython in 397 programs, plus the three that use jobs
  (`jobs_basic`, `jobs_many`, `mandel_jobs`) once jobs run inline; those three were checked against
  the default collector's output. The three programs that still differ:
  - `reflect_gc` checks how many collections the incremental collector makes in its test mode. The
    mini collector has no incremental mode.
  - `poison` keeps a raw pointer without a root and expects the object to be freed and poisoned. A
    conservative collector keeps it, which is the opposite outcome by design.
  - `generator_dropped`: the generator that a dropped generator holds (`holder.held`) is closed at
    the end of the program instead of right after its holder. The likely cause is a stale pointer
    to the holder in a callee-saved register of `close_suspended_generators`, which keeps the holder
    alive for one more collection. This is false retention, the known cost of scanning roots
    conservatively. SPEC.md 5.2 A8 allows it: a dropped generator is closed when the collector
    reclaims it, a listed difference from CPython (8.1). Fixed since (section 9.9).

`churn.py` keeps about 3,500 nodes alive at its peak (6 kept lists and the current one), plus each
round's strings and dict. On a 32-bit core it needs an arena of 176 KiB (172 KiB fails). The
collector now says why an allocation fails (`gc-mini: N bytes asked for: live, free, largest free
block`), and for churn it is fragmentation, not the live set: at 168 KiB, 97 KiB is live and 63
KiB free, but no free block is larger than 1.2 KiB, and a list's buffer of 1.5 KiB does not fit.
Placing large blocks at the end of a free block (section 9.3) does not change churn's threshold:
its large blocks are list buffers that grow and move among small nodes. A compacting or
size-segregated arena for the buffers is open point 11. The object header on 32-bit targets is in
section 9.14.

### 9.2 The register VM, its backend and the REPL

**What is built.**

| Part | Where | Size |
|---|---|---|
| Opcode list (157 opcodes) | `runtime/vm/opcodes.def`; the compiler's copy is checked against it by `tests/vm_test.py` | |
| VM: loader, linker, dispatch loop, natives | `runtime/vm/vm.cpp`, `vm.hpp` | ~2,000 lines then (now vm.cpp ~8,600, and `dynamic.inc` ~6,300) |
| Desktop runner | `runtime/vm/shvm_main.cpp`, built by `runtime/vm/build.py` | |
| Backend: HIR to images | `compiler/ocaml/src/vm/vmgen.ml` | ~1,400 lines then (~4,800 now) |
| Commands | `snakehead build --vm FILE [-o IMG]`, `snakehead run`, `snakehead repl [--device CMD]` (`compiler/ocaml/src/cli/vm_cmd.ml`, `repl.ml`) | |
| Board firmware | `runtime/mcu/vm_main.cpp`; `runtime/mcu/build.py --vm`; `runtime/mcu/boards/pico` | |
| Tests | `tests/vm_test.py`: `tests/vm/cases/*.py` against CPython, a REPL transcript, and with `--corpus` every program of `tests/corpus_test.py` the VM compiles (section 9.5) | |

**What the VM covers.** Typed code of the subset that small programs use: int, float, bool, str,
None, `list`, `dict` with int or str keys, tuples, classes with single inheritance, virtual
methods and `super()`, dataclasses (`__init__`, `__eq__`, `__repr__`), user exceptions derived
from the built-in ones, `try`/`except`/`else`/`finally` (with `break`, `continue` and `return`
through `finally`), comprehensions, f-strings, `isinstance`, generators (section 9.4),
closures, lambdas and function values (section 9.5), and 71 built-in functions and methods as
natives. A construct outside it is refused at compile time with "not supported by the VM yet";
`tests/vm_test.py --corpus` checks that what it does compile runs as CPython runs it. Since
added: `Any` and dynamic code (sections 9.7, 9.8), `with`, typed sets and the fixed-width
types (section 9.9), modules (section 9.5), `u64`, frozensets, frozen dataclasses, named tuples and
fields that may be read before they are set (sections 9.11 and 9.12), and coroutines (section 9.13).
Open point 5 has what is left. `runtime/vm/build.py --sanitize address` builds a
shvm under AddressSanitizer that these suites run on (`path`): a read or a write of a freed
block, of the C heap or of the collector's arenas, or past the end of a C heap block is reported.

**Where the first prototype differed from sections 3 to 7.**

- **Dispatch** was a `switch`, and **conditions** a compare into a register then `JT`/`JF`. Computed
  goto and the fused jumps came since (section 9.6).
- **The image** was parsed into RAM structures at load, its functions' code copied. Since then it is
  run in place from flash or copied, as the build's `--image` says (section 6). Links between images are by name: functions, classes, globals and
  natives. That is what lets each REPL chunk use the definitions of earlier chunks.
- **Registers** are untyped 8-byte words, as section 4.1 says. The variables' registers carry
  their types in the image (section 4.2; image version 10). The loader checks them: an
  instruction that writes a value of a fixed kind (an int, a float, a reference, an Any) into a
  variable's register, or a `MOV` between two variables' registers, must agree with the
  register's type, or the image is refused (`verify_registers`). The collector reads those
  registers by their types and checks them again; it marks the temporaries conservatively, so no
  stack maps are needed yet. An image that a program loads from outside while it runs has the types of all its instructions'
  operands checked first (`runtime/vm/verify.cpp`; [loading.md](loading.md), section 3).
- **Lists** keep their elements at their own width (section 9.3). **Dicts** still hold 8-byte
  words as values.
- **Register file**: 65,536 slots and 1,000 frames on 64-bit; 512 slots (4 KiB) and 64 frames on
  32-bit. Running past either raises `RecursionError`.

**Results.**

| Check | Result |
|---|---|
| `tests/vm_test.py`, shvm | 8 programs match CPython (stdout, exit status, the uncaught exception); the REPL transcript matches (18 results: redefinition, an exception, a compile error, a class, a loop, a KeyError, a generator kept across chunks) |
| the same transcript, device = QEMU mps2 (Cortex-M3), FreeRTOS, the VM over UART0 | the same output; the whole session takes 4.3 s, including QEMU's start |
| the same transcript, device = FreeRTOS's POSIX simulator (`build.py --vm --board posix`) | the same output |
| VM firmware, QEMU mps2 (`build.py --vm`) | text 311,040 B, data 916 B, bss 188,568 B (300,384 B of text before typed lists) |
| VM firmware, Pico (`boards/pico`, -Os) | text 350,916 B (flash), data 97 B, bss 182,960 B (arena 128 KiB, FreeRTOS heap 40 KiB); links, not run here (no RP2040 emulator). Before typed lists: 339,036 B |
| a program compiled to C++ (`tests/vm/cases/classes.py`), Pico | text 293,468 B, bss 177,792 B |
| images of the test programs | 0.8 to 3.3 KB each |

The VM's code is about 60 KB more than a C++ program's runtime. A program's image is several
times smaller than its compiled code: the benchmark below is a 1,175-byte image against about
4.5 KB more text when compiled to C++.

**Speed.** The benchmark: `fib(30)`, a float loop of 5,000,000 iterations, a sieve of
2,000,000, and 300,000 dict updates with string keys. Desktop, x86-64, clang 18 -O2:

| | total | fib(30) | loop | sieve | words |
|---|---|---|---|---|---|
| CPython 3.14 | 0.37 s | 0.07 s | 0.17 s | 0.18 s | 0.05 s |
| the VM (shvm) | 0.37–0.44 s | 0.09 s | 0.12 s | 0.17 s | 0.05 s |
| C++, release profile | 0.06 s | | | | |

On QEMU's Cortex-M3, with a smaller size (`fib(22)`, 200,000 iterations, sieve 8,000, 20,000
updates), the same program took about 0.5 s on the VM and 0.25 s compiled to C++ (-Os). That is
QEMU wall time with the start subtracted, which gives a ratio, not a cycle count. The VM is near
CPython's speed and a few times slower than the C++ path. Calls are the weakest point (fib is
slower than CPython's). Computed goto and fused compare-and-jump came since (section 9.6).

### 9.3 Lists at their elements' width

A list in the VM is the runtime's own `ListObject<T>`, with T the element type's: `bool` (1 byte),
`Int` and `double` (8 bytes), `Object*` (a pointer: 4 bytes on the RP2040), or, for an element
the compiler has no narrower type for, an 8-byte word. It is the same object the C++ path makes,
so a list passed between the two needs no conversion, and the runtime's own operations work on
it: `sum()` of a `list[float]` is `list_fsum`, CPython's compensated sum.

- **The instructions.** Get, set and append have one instruction per kind (`LGETI`, `LSETB`,
  `LAPPENDR`, ...): the compiler knows the element type, as with typed registers (section 4.2),
  and the hot path has no test. `NEWLIST`, `DKEYS` and `DVALUES` name the kind of the list they
  make. The rest (length, slices, `in`, the list methods, printing, equality) finds the kind
  from the list's object and goes through `visit_list`.
- **The collector.** A list of bools, ints or floats has nothing to scan. A list of references is
  traced precisely (each element marked as a pointer), no longer scanned as words that might be
  pointers. A list of `Any`s is traced by each word's tag; only a list of raw words that the VM
  makes for itself (a sort's keys, positions) is still scanned conservatively
  ([moving_gc.md](moving_gc.md), 4.5).
- **Registers cleared after each run.** The register file is in bss, a conservative root as a
  whole. `run()` now clears the registers used, so that a REPL chunk's temporaries do not keep a
  dead list alive into the next chunk.
- **Large blocks at the end of a free block.** The mini collector took every block from the start
  of the first free block that fits, so the small object made next sat right after a large one,
  and freeing the large one left a hole fenced off from the rest. Blocks of 1 KiB and more now
  come from the end of the free block. That is the difference between the two REPL sessions
  below.

**On QEMU's Cortex-M3 (32-bit), a 128 KiB arena, the VM's REPL:**

| Chunk | Before | After |
|---|---|---|
| `xs = [True] * N` | 8,000 works, 16,000 is out of memory | 100,000 works (of 8, 16, 32, 64 and 100 thousand, one after another) |
| `ys = ["ab"] * N`, each session fresh | 14,000 works, 16,000 is out of memory | 24,000 works |
| `ys = ["ab"] * N`, then `ys = [""]`, for 16, 20, 24, 28 thousand in one session | 16,000, then out of memory | all four (28,000 references: 112 KiB of a 121 KiB arena) |

Before the change to placement, the second chunk of the last row failed with 376 bytes live and
121 KiB free, but a largest free block of 64 KiB.

**Checks.** `tests/vm_test.py`, with the new `tests/vm/cases/typed_lists.py`, passes on shvm,
on shvm with a 256 KiB arena (12 collections during `typed_lists.py`), on QEMU and on the POSIX
simulator. The corpus with the mini collector gives the same results as before. The cost is
code: 10.5 KB more text on QEMU, 11.9 KB on the Pico, for five instantiations of the list
operations.

Fixed on the way: `print(xs, xs.pop())` printed `xs` before the pop. CPython turns each argument
into text only once all are evaluated, and the VM now does too.

**Lists of the fixed-width types** (open point 9; image version 21). A `list[u8]` keeps one byte
an element, a `list[i16]` two, a `list[f32]` four: the runtime's `ListObject<std::uint8_t>` and
the like, the C++ path's own lists of those types. The image's type of a list names its storage
kind (`i8` ... `u32`, `f32`, or 0 for the five kinds above), and `NEWLIST` makes the list of
that kind. A register still holds such an element as an int or a float, wrapped by the
arithmetic already, so only the list's own instructions change: `LGETV`, `LSETV` and `LAPPENDV`
read and write an element at its width (from image version 34 on a word after each names the kind, for the JIT alone: [jit.md](jit.md), 5) through `visit_list`, as the rest of the list operations
(slices, `in`, `index()`, `count()`, `*`, `+`, `reverse()`, `==`, printing, iteration) do;
`bytes()` and `bytearray()` of a list of ints, `bytearray.extend()` and the `math` functions of a list take one of each width.

| `[u8(1)] * N` | shvm, N = 10,000,000 (a 64 MiB arena) | QEMU's Cortex-M3, N = 100,000 |
|---|---|---|
| as a list of ints (before) | out of memory (80 MB) | out of memory (800 KB) |
| at its width (after) | runs: 18.5 MB peak RSS, of which 13.2 MB is any program's | runs (100 KB) |

The cost is code: seven more instances of the list operations, 45 KB of text on QEMU's
Cortex-M3 (the same program: 673,832 bytes with them, 628,512 without). The build option `--narrow-lists off`
(`SNAKEHEAD_VM_NARROW_LISTS=0`, docs/build.md) keeps such a list as a list of ints or floats
instead, with the same answers, and leaves those instances out. `tests/vm/cases/fixed_lists.py`
checks the operations against CPython, on shvm with either setting and on QEMU.

Fixed on the way, in the checker: `[int(x) for x in xs]` of a `list[u8]` was refused ("a u8 where
an int is expected"): the element of a comprehension dropped the conversion's own marker along
with a fixed-width value's (`Types.unwiden`).

### 9.4 Generators

A Python generator suspends only its own frame: a `yield` can only be in the generator's body,
not in a function it calls. So a generator needs no stack of its own, and none of FreeRTOS's
tasks (a task's stack is 1 to 4 KiB on the RP2040). It is a heap object holding its frame's
registers while it is suspended:

| Field | 32-bit size |
|---|---|
| the object header | 8 B |
| its function, where it resumes, its state, the register a sent value goes to | 16 B |
| its registers, copied | 8 B each |

`count_up` of `tests/vm/cases/generators.py` (3 registers) is 48 bytes on the Pico; the largest
generator there (`nested`, two nested loops over generators, 14 registers) is 136 bytes.

**Three instructions.**

- `GEN` is a generator function's first instruction. The call itself is an ordinary `CALL`
  (the caller does not need to know it calls a generator function): `GEN` copies the frame, which
  holds the arguments, into a new generator, and returns it as the call's result.
- `RESUME A B C mode` copies the generator `R[B]`'s registers into a window just above the
  resumer's registers and pushes a frame there, as a call does. The window moves: a generator
  resumed from two places runs at two addresses, which is fine because registers are addressed
  relative to the frame's base. The mode says what the resumer wants: `next`, `send` (`R[C]` is
  the value sent), `throw` and `close` (the exception is raised at the `yield` the generator is
  suspended at, so the handlers around it see it), or a for loop.
- `YIELD A B C` copies the registers back into the generator, keeps where it resumes, pops the
  frame and gives `R[A]` to the resumer. With C set, `R[B]` receives the value sent at the next
  resumption (`x = yield v`).

**The end of a loop is a flag, not an exception.** In the for-loop mode, the generator's end
writes 1 into `R[A+1]` (and its return value into `R[A]`, which `yield from` reads); the loop
tests it with `JT`. `next()` gets `StopIteration` instead, as in CPython. `yield from` is a loop
of `RESUME` and `YIELD` passing each value up and each sent value down. A for loop over a
generator call that is left early (`break`, `return`) closes the generator, as CPython does when
the loop drops it, so its `finally` clauses run then; one over a generator held in a variable
leaves it open.

**Exceptions.** An exception leaving a generator's frame finishes the generator; a
`StopIteration` becomes `RuntimeError` (PEP 479, the runtime's own `stop_iteration_left`); a
`GeneratorExit` that `close()` raised ends `close()`. Resuming a running generator is
`ValueError: generator already executing`, sending a value to one not started is `TypeError`,
and a `yield` answering `close()` is `RuntimeError: generator ignored GeneratorExit`, all as
CPython words them. The unwinder now looks up a caller's handlers at its call, not at the
instruction after it: before, a call that was the last instruction of a `try` body was outside
the handler's range (the code generator rarely emits one).

**The collector.** A suspended generator's registers were traced conservatively, as the register
file was then (both are traced by the registers' types since: [moving_gc.md](moving_gc.md), 4.5). A finished generator clears its registers, so it keeps nothing alive.

**Checks.** `tests/vm/cases/generators.py` and `generator_edges.py` (for loops, `next` with and
without a default, `send`, `throw`, `close`, `try`/`finally` in a generator, `yield from` with a
return value, recursion through `yield from`, generator methods, the errors above, and 60
suspended generators holding lists while the collector runs) match CPython on shvm, on shvm with
a 128 KiB arena (39 collections in `generator_edges.py`), on QEMU's Cortex-M3 (the programs fed
through the REPL) and on the POSIX simulator. A REPL session can keep a generator in a global
and resume it from later chunks. A loop over a generator of 3,000,000 values takes 0.09 s on
shvm and 0.12 s on CPython 3.14. The firmware grew by 2.7 KB of text on QEMU (313,712 B) and on
the Pico (353,640 B).

**Dropped generators (SPEC.md 5.2 A8), built since.** A generator suspended inside a handler's
region (`try`/`finally`, `try`/`except`, `with`) and dropped unfinished is closed as the C++ path
closes it, through the same collector hook:

- **The keep test.** The VM's generator type is recorded for rescans (a `YIELD` copies registers
  into it without the barrier) and has a `keep` test: suspended, with its `YIELD` inside a
  handler's region. A collection that does not reach such a generator hands it over instead of
  freeing it.
- **When it is closed.** Every 64th return calls `collect_step()`, as the C++ path collects between
  frames: a collection once a quarter of the arena was allocated, so there is room left to run
  the cleanups. The generators handed over are closed there: `GeneratorExit` at the `YIELD`, the
  cleanups run above the top frame, and what they raise, or a `yield` in answer, is reported as
  "Exception ignored" and dropped. Closing them only when an allocation fails would not work: what
  they hold is live until they are closed, so a full arena stays full.
- **At the end.** A program's end closes the rest as `close_suspended_generators` does: the
  unreached ones first (a whole collection, again until none is left, the last made first), then
  the ones globals still hold, in the order they were made; after the report of an uncaught
  exception, as CPython closes them once the traceback lets go. A REPL chunk's end closes the
  unreached ones only.
- **False retention.** Before those collections the VM clears its frame records and the dead part of
  the C stack, where the dispatch loop's dead frames hold the last generator's address. Without
  that, a dropped generator was closed one collection late, out of CPython's order (open point 7).

`tests/vm/cases/generator_gc.py` drops 300 generators: with a 128 KiB arena about 250 are closed
during the run and the rest at the end, with the default arena all at the end. The corpus's three
generator programs now match CPython (the one pinned difference, SPEC.md 8.1 item 1, as on the
C++ path). Also fixed: a traceback's `<module>` line is the main guard's `main()` call, not
`def main`, on the VM and in the C++ path's source map. Text: Pico 362,528 B (+1.4 KB).

A generator's return value is its `StopIteration`'s value since section 9.11; `yield from`
gets it through the loop mode. `close()` and, since section 9.10, `throw()` on a generator
delegating with `yield from` are passed to the inner one.

### 9.5 Closures and function values

**A function value** is a heap object: the function, and what it captured. The compiler already
decides how a closure shares each outer local (Check.make_closure): a local assigned once is
read by value when the closure is made; one assigned again, or written by the closure
(`nonlocal`), lives in a cell the function makes when it starts, which the closure captures
instead. The VM keeps that decision: a capture is a value or a cell, and a cell is a 1-tuple
(`GETF r 0`, `SETF r 0`).

| Instruction | What it does |
|---|---|
| `FUNC A B C f` | `R[A]` = the function f as a value, with the captures `R[B]`, ..., `R[B+C-1]` (none for a module function used as a value) |
| `BIND A B f`, `BINDV A B slot` | `R[A]` = `R[B].m` as a value: the method, or its override from the object's vtable, bound to the object |
| `CALLF A B` | calls the value `R[A]` with `R[A+1]`, ..., `R[A+B]`; the result into `R[A]` |

A closure's frame is its parameters, then its captures (then `self`, for a closure in a method
that reads it), so `CALLF` copies the captures after the arguments and the body reads them as
registers. A bound method's object goes where the value was, as the first argument. A closure
that is a generator works with no more: `GEN` copies the captures with the rest of the frame.

On a 32-bit target a function value is 24 bytes and 8 per capture: a lambda with one capture
is 32 bytes.

**`key=`.** `sorted`, `list.sort`, `min` and `max` with a key are natives that call the function
value back (`call_value`, a nested run of the dispatch loop, as a `__repr__` is called). The
keys are kept in lists on the collector's heap, so an exception the key raises leaves nothing
behind; the sort is stable, as CPython's.

**REPL.** A later chunk may define a subclass that overrides a method, so in a chunk every
method call goes through the vtable (`CALLV`); a compiled program calls a method no subclass
overrides directly. Before, a method defined in one chunk kept calling the base's method after
a later chunk overrode it.

**The corpus.** `tests/vm_test.py --corpus` compiles each of the 305 programs of `tests/cases`
for the VM and runs those it accepts against CPython (stdout and exit status). The first run
accepted 69 and 18 ran as CPython. The differences were bugs, now fixed:

- A module whose only top-level code is `if __name__ == "__main__": main()` has no start
  function: its image had no entry and ran nothing. The entry is now the function the guard
  calls.
- Arguments given by keyword out of order with a default left out were evaluated in parameter
  order, not as written.
- `0 < f() < 20` evaluated `f()` twice.
- An int compared with a float was compared as two ints' bits. It is now `CMPIF`, CPython's
  exact comparison (`9007199254740993 == 9007199254740992.0` is false).
- `x << 64` was `x << 0`: the runtime's `lshift` and `rshift` are used now.
- A field narrowed by `is not None` and None again by its next use crashed. `NOTNONE` raises
  CPython's AttributeError (or the TypeError when it is passed on), as the C++ path does.
- An uncaught `SystemExit()` printed a traceback.
- A `for` loop letting go of a generator (break, return, an exception) now closes it as CPython
  does when it drops it: what the close raises, or a `yield` answering it, is reported as
  "Exception ignored" and dropped. Only a loop over a call closes it; a loop over a generator
  held in a variable leaves it open.
- Now refused when compiling, where they were run wrong or failed at load: `sys.argv` (read as
  None), a built-in method the VM has no native for (it failed when the image was loaded; the
  compiler now has the VM's list of natives, which `tests/vm_test.py` compares with vm.cpp's),
  a field narrowed by `isinstance()` read again, and a class whose fields may be read before
  they are set.

Now 58 programs compile and 55 run as CPython. The other 3 close a dropped generator when the
collector reclaims it or at the program's end (SPEC.md 5.2 A8), which the VM did not do yet; it
does now, and all 58 run as CPython (section 9.4). The same results with a debug build and a 1 MiB arena.

**Every program of corpus_test.** `--corpus` now runs the whole program list of
`tests/corpus_test.py` (tests/cases, tests/corpus, the module programs, the packages run as
`python -m`, the import cycles, the reports, the inferred and the VM's own cases), not only
`tests/cases`; the host programs have their own list. The VM compiles all 412.
The first run found one bug: a module's initialisation ran at every import of the module, not
at the first. A diamond of imports ran a top twice, and an import cycle never ended (a member's
import of the module whose top was running ran it again). It now runs once, as the C++ path's
(`lower_init`): marked as started before the top runs, unmarked when the top raises, so a later
import runs it again, as CPython does with a module whose top raised. All 412 now run as
CPython, or as the C++ path's pinned difference (`generator_scope_exit`, SPEC.md 8.1 item 1),
on a machine whose CPython has `math` built in: where it does not, `shadow_math`'s local
`math.py` hides the standard module from CPython itself, on either path.

**Checks.** `tests/vm/cases/closures.py` and `closure_edges.py` (closures by value and by cell,
`nonlocal`, a cell for a parameter, closures in closures, in methods reading `self`, in
generators, lambdas in lists, bound methods with an override, recursive inner functions,
`key=`, an exception from a key and from a closure) match CPython on shvm, on QEMU's Cortex-M3
and on the POSIX simulator; the REPL transcript keeps a closure across chunks. Text grew by
6.7 KB on QEMU (320,416 B) and on the Pico (360,344 B), most of it for the `key=` natives.

### 9.6 Speed: fused jumps, counted loops, computed goto

**What is built.**

- **Compare and jump.** `JFLTI A B` + a 32-bit offset word (and `JFEQI`..`JFGEI`, `JFEQF`..`JFGEF`)
  compares two registers and jumps if the comparison is false. `vmgen`'s `jump_unless` emits one
  for an `if` or `while` whose test is a comparison of two ints or two floats, in place of a
  compare into a register followed by `JMPF`.
- **Counted loops.** `for i in range(a, b, k)` with a constant step tests once before the loop;
  then `FORLT A B C` (or `FORGT` for a negative step) adds `R[C]` to `R[A]` and jumps back while
  `R[A] < R[B]`. The backward jump keeps the interrupt check (Ctrl-C) that `JMP` does.
- **Computed goto.** With GCC or Clang the dispatch loop jumps through a table of label addresses
  built from `opcodes.def`; `-DSNAKEHEAD_VM_SWITCH` keeps the `switch`. On the Cortex-M0+, GCC
  compiled the `switch` into a call of `__gnu_thumb1_case_si` at every instruction; the table is
  now a load and a `mov pc`. An opcode out of range goes to the same "bad opcode" error as before.

**Measurements.** Best of three runs on the desktop (`shvm`, seconds):

| Benchmark | Before | Fused jumps + FORLT | + computed goto | CPython 3.14 |
|---|---|---|---|---|
| fib (recursive calls) | 0.061 | 0.059 | 0.056 | 0.074 |
| gen (generators) | 0.114 | 0.099 | 0.100 | 0.170 |
| loop (int loops) | 0.072 | 0.064 | 0.069 | 0.153 |
| sieve (lists) | 0.076 | 0.068 | 0.066 | 0.155 |
| words (str, dict) | 0.046 | 0.045 | 0.050 | 0.061 |

The fused jumps and `FORLT` save 10 to 15 % on loops. On a desktop x86 the computed goto is
within noise: its branch predictor already handles the `switch`. Its gain is expected on the
M0+, which has no branch predictor and no table-branch instruction; QEMU is not cycle-accurate,
so that is to be measured on hardware (open point 4). Text: Pico 361,168 B (+824 B), QEMU
321,448 B (+1,032 B).

**Checks.** `tests/vm_test.py` all OK on shvm, on a debug build, on QEMU's Cortex-M3 and on the
POSIX simulator; the corpus as in section 9.5 (58 compiled, 55 as CPython); the `switch` build
still compiles.

**The two ideas left (open point 8), measured.**

- **The pc stored only where it is read.** The loop stores the instruction's address into its
  frame at every instruction (`fr->ip = ip`), for the handlers and the traceback to read when
  an exception leaves. A version that kept it in a local and stored it only where an exception
  leaves the loop, or a call or a yield leaves the frame, ran no faster on the desktop (best of
  nine: fib 0.059 s and 0.058 s, gen 0.110 and 0.114, loop 0.070 and 0.072, sieve 0.059 and
  0.067, words 0.046 and 0.046). It is not done. On the M0+ the store is one `str`
  (2 cycles) an instruction.
- **Hot registers in locals.** The loop's own state (`ip`, the register base `R`, the image)
  is in locals, which the compiler keeps in machine registers. The VM's registers themselves
  stay in the register file: the collector reads them there (section 4.2), as do the natives
  and the frames a call pushes, so keeping one in a machine register across instructions would
  need a write-back at each of those, that is a compiler of its own (a JIT, section 7), not a
  change to the loop.

What remains of point 8 is measuring on the RP2040 itself, which needs the board (open point 4).

### 9.7 Explicit `Any` in the VM

**What is built.** An `Any` (SPEC.md 3.2) is one word (section 4.4):

| What it holds | The word |
|---|---|
| None | 0 |
| False, True | 6, 7 |
| an object (str, list[Any], dict[str, Any], an instance) | its address |
| an int in [-2**47, 2**47) | 0xFFFF in the top 16 bits, the int in the low 48 |
| a larger int | the address of an `IntBox` (one `Int` word, small or big) |
| a float | its bits plus 2**49; every NaN made the canonical one first |

- **Why one word:** registers, fields, list elements and generator frames all hold one word, so
  an `Any` goes everywhere a typed value goes with no change to calls, frames or containers.
  `list[Any]` is a list of the word kind (W), whose words the collector tells apart by their
  tags; a pointer's word is the address itself. A float needs no allocation, unlike boxing it.
- **Opcodes:** `BOX` (a typed int, float or bool into an `Any`; an object is already one),
  `ANYIS` (isinstance of an int, float, bool, str, list, dict or a class: `isinstance(True, int)`
  holds, as in CPython) and `UNBOX` (the read after a test, or `snakehead.types.narrow()`): the runtime's
  own `TypeError` texts, the field named for a field read again, and a bool read as an int
  refused as on the C++ path. `x is obj` compares the words.
- **The runtime's `Any`:** `to_any` and `from_any` convert a word to the 16-byte
  `snakehead::Any` and back, for the runtime's errors now and its dynamic operations next.
- **Image version 5** (the opcodes and a type tag for `Any`).

**Checks.** `tests/vm/cases/any_values.py`: ints on both sides of 48 bits and of 64-bit ones,
floats (inf, nan, -0.0), bools, None, strs, lists, dicts and objects in `list[Any]` and
`dict[str, Any]`, a field of type `Any` and `snakehead.types.narrow()`'s `TypeError`, on shvm, a debug
build with a 128 KiB arena, QEMU's Cortex-M3 and the POSIX simulator. The corpus's
`any_values.py` now compiles: 59 programs, all as CPython. Programs whose classes define
`__eq__(self, other: object)` now reach the backend; `==` calls a user `__eq__` since
section 9.11. Text: Pico 367,328 B (+4.8 KB).

### 9.8 Dynamic code

**How it is written.** Dynamic typing is opt-in, per module: a file with the line
`# snakehead: dynamic` near its top, and the REPL's input (`snakehead repl`; `--typed` checks it as
a typed module instead). Other modules keep today's checks.

- **First as an ordinary module** (`Front.load_program`), its types inferred (dynamic-speed.md, 1): one that
  passes is no more dynamic than any other. What follows is of one that does not, and of the REPL's.
- **The rewrite** (`compiler/ocaml/src/semantic/dynamic.ml`, before the checker): each name without a hint that inference
  finds no type for (dynamic-speed.md, 2), and every one in the REPL, becomes an `Any`:
  - parameters get `: Any` (a method's `self` excepted);
  - a function without a return annotation gets `-> Any`, `-> None` where it returns no value,
    `-> Iterator[Any]` where it yields, and the protocol's type for `__str__`, `__len__`,
    `__eq__` and the other dunders whose result Snakehead types;
  - locals, globals and `self.x = v` in `__init__` are declared `Any`;
  - a `for` loop assigns its variables from hidden ones, so that a typed iterable (a `range`)
    still runs typed.
  Annotated names keep their types and are checked as in any module.
- **The checker** builds a dynamic operation (`Hir.Dyn`) where an `Any` of such a module is used
  without narrowing: arithmetic, comparisons, `in`, truth, attributes, method calls, calls,
  indexing, `len`, `str`, `repr`, `int`, `float`, `abs`, `next`, f-strings, `print` and `for`.
  Where an `Any` flows into a typed place (an annotated parameter, a field, `range(n)`), it is
  converted when it runs (`Hir.DynTo`): an int where a float is expected, None where an
  `Optional` is, a list copied into a `list[T]` element by element; otherwise `TypeError`
  ("expected int, got str"). A display (`[1, "a"]`, `{"k": v}`) with nothing expected holds
  `Any`s; a typed list flowing into an `Any` is copied into a `list[Any]` where it was made there
  (`s.split()`), and held by reference where something else holds it too. (`BOX`'s third form, C = 2; image
  version 30). What becomes of the list that a `list[T]` is copied from is `DYNTO`'s C, and the high four bits of a parameter's
  kind for a call that dynamic code makes: 0 no change of it from then on, 1 nothing, 2 none until the call ends, 3 its items
  given back then, 4 a `TypeError` (docs/design/dynamic-speed.md, 4; image version 31).
  A typed field, a result or what a generator yields is boxed by its type when dynamic code reads
  it, a list's tuples too; a typed dict that holds ints, floats or bools as plain words (a
  `dict[int, int]`, a `dict[str, float]`) is a `TypeError` there, as storing one as an `Any` is
  an error when compiling: make it a `dict[str, Any]`.
- **The C++ path** (all five stages) lowers each `Dyn` to a function of the shared runtime, its
  operands boxed (a typed list as the VM boxes it): the common ones to one
  of their own, which tests for ints, floats and the class the place saw last before anything else
  (`snakehead::dyn::add`, `lt`, `getattr`, `callmethod`...; docs/design/dynamic-speed.md section 8), the others to
  `snakehead::dyn::run(Op, name, {operands})`, which is `eval` and a safe point; a typed result is read back (`as_bool`, `as_int`, ...; an
  unpacking's tuple as the `std::pair` or `std::tuple` the C++ holds), and each `DynTo` to
  `snakehead::dyn::to_int` and the rest (`to_list_int` and the others for a typed list, a copy;
  `to_dict` copies a dict of any key whose keys are strs). A comparison of two `Any`s in a chain
  is the dynamic one, as on the VM, and a local read where it may not be assigned yet goes
  through `builtin:bound` (UnboundLocalError). What it runs:
  - stage 1: None, bool, int, float and str with CPython's results and errors; `list[Any]` and
    `dict[str, Any]` (indexing, slices, `del`, `+`, `*`, `+=`, `in`, `==`, `len`, their common
    methods); str methods; `for`; `print` and f-strings of an `Any`;
  - stage 2, in `runtime/src/dynamic.cpp` over `snakehead::Any`: tuples (`tuple_type` over a
    list of `Any`s: indexing, slices, `+`, `*`, order, `count`, `index`, unpacking with CPython's
    ValueErrors, `%` formatting), dicts of any hashable key (`DictObject<AnyKey, Any>`, with
    CPython's hashes of None, bool, int, float, str and tuple, so 1, 1.0 and True are one key,
    and its methods: `get`, `pop`, `setdefault`, `update`, `popitem`, `copy`, `clear`), dict
    views (live `len`, `in` and repr), sets with CPython's table (`setobject.c`'s probing,
    resizing, merging and pop finger, so they print and iterate in CPython's order; every set
    method and operator), ranges, and `iter`, `next`, `enumerate`, `zip` and `reversed`;
    `sorted(reverse=)`, `min`/`max(default=)`, `sum(start=)`, `divmod`, `round`, `hash`,
    `tuple`, `set`, `dict`, `isinstance(x, tuple/set/range)`;
  - stage 3, classes: the compiler writes one `snakehead::dyn::ClassTable` for each class of a
    dynamic module (`compiler/ocaml/src/lower/dyn_tables.ml`), filed when the program starts by a
    variable's initialiser in the module's source or implementation unit, so that no importer compiles it again (`register_class`, as `register_exception_str` files an
    exception's `__str__`): its own fields (each read boxed, written through `to_int` and the
    rest), its own methods (a function that takes the arguments the runtime bound, converts
    them, fills an omitted one from its default, calls the member and boxes the result) with
    their parameters' names, kinds and defaults, its class attributes (the `_dyncls_C$_x`
    module variables), and, on the root of a chain of plain classes, the member `dyn_attrs_`
    that holds the attributes set after `__init__` (a dict, made at the first). The runtime
    finds a table by the object's descriptor and walks the bases: `o.x` reads a field, an
    extra attribute, a method (a bound method object, `<bound method C.m of ...>`) or a class
    attribute, in CPython's order; `o.x = v` a field or an extra attribute; `o.m(...)` binds the
    arguments as CPython does (keywords, keyword-only parameters, defaults, and its TypeErrors:
    `C.m() missing 1 required positional argument: 'k'`, `takes 2 positional arguments but 3
    were given`, `got an unexpected keyword argument`, `got multiple values for argument`).
    The operators call the dunder methods: `__add__` ... `__xor__` and their reflected forms,
    `__iadd__`, `__eq__` ... `__ge__` (with the swapped one, `!=` as `__eq__` negated),
    `__neg__`, `__pos__`, `__invert__`, `__abs__`, `__len__`, `__bool__`, `__contains__`,
    `__getitem__`, `__setitem__`, `__delitem__`, `__call__`, `__hash__` (a class with `__eq__`
    and no `__hash__` is unhashable), `__repr__` and `__str__` (print of a list of objects
    included: `register_class` sets the repr hook); and `getattr`, `hasattr`, `setattr`,
    `callable` and `pow` are built in;
  - stage 4, function values and generators: a function boxed into an `Any` (`g = f`, a lambda,
    a nested def) is a `snakehead::dyn::FnBox<Sig>` holding its `snakehead::fn` with a
    `FuncInfo` (its name as CPython's errors give it, `values.<locals>.<lambda>` for a closure,
    and its parameters' names, kinds and defaults) and a function the compiler writes where it
    boxes it (`Dyn_conv.function_text`) that converts the bound arguments, fills an omitted one
    from its default and boxes the result; a call binds the arguments as a method's are
    (keywords, defaults, CPython's TypeErrors). `sorted`, `min`, `max` and `list.sort` take
    `key=`. A generator boxed into an `Any` is a `GenAdapter<T>` over it, an iterator of
    dynamic code (`DynIterator`, an `Iterator<Any>`): `iter()`, `enumerate()`, `zip()` and a
    `for` over an `Any` (`snakehead::dyn::iterate`) step one value at a time, as the VM's do, so
    an endless generator can be left with `break`, `zip` stops at its shortest source without
    reading the others further, `in` and unpacking consume only what they need, and a list
    appended to inside its loop is read to its current end;
  - stage 5: every `tests/vm/cases/dynamic_*.py` runs through the C++ path in the corpus test
    and gives CPython's output, exit status and report.
  What is left stops: when it compiles, with "... does not compile to C++ yet (snakehead run
  runs it)" (an `Any` converted to a type the runtime has no conversion for), else when it runs,
  with a TypeError "... does not run on the C++ path yet" (a parameter of a class type of a
  function or method called from dynamic code, a default that is a nested def's local). A str, a
  dict, a set or a view is iterated over the values it had when the iterator was made, as on the
  VM; a dict or a set whose size changes during its loop raises CPython's RuntimeError, on both. A
  class's table also says what `@dataclass` generated for it (its `repr`, `==`,
  order and hash, over the fields it names). The set table is the VM's algorithm written
  again over `Any` (the VM's is over its own words); the hashes are the same functions. A value
  only dynamic code makes reaches errors.cpp's report of an exception's args through a hook its
  first operation (or a class table) sets, so the VM's image does not link this engine (Pico
  text 437,040 B, +184 B in all since stage 1). Its tests: `tests/cases/dynamic_cpp.py`,
  `dynamic_cpp_containers.py`, `dynamic_cpp_classes.py` and `dynamic_cpp_functions.py`, and the
  VM's `dynamic_*.py` cases, in the corpus test.

**Where the operations are.** In the shared runtime:

- `runtime/include/snakehead/dynamic.hpp` and `runtime/src/dynamic.cpp`: the operations on the
  values every engine shares (None, bool, int, float, str) over `snakehead::Any`, with CPython's
  results (`7 / 2` is 3.5, `True & False` is a bool, `2 ** -1` a float) and CPython's texts
  (`unsupported operand type(s) for +: 'int' and 'str'`, `can only concatenate str (not "int")
  to str`, `'<' not supported between instances of 'str' and 'int'`, `object of type 'int' has
  no len()`). An operand they do not know makes them answer false.
- `runtime/vm/dynamic.inc` (part of `vm.cpp`): the VM's own values. Lists and `dict[str, Any]`
  (indexing, `+`, `*`, `in`, `len`, their common methods), objects of script classes (fields by
  name, methods found up the base chain, bound methods, the dunder methods for operators,
  `len`, indexing and `in`), function values, generators (`next`, `for`), and str methods
  through the VM's natives. Then the shared runtime's error texts.
- **What both engines share** of a str's methods (`dyn::str_call`), of `%` formatting, `pow(a, b, m)`,
  `round`, `hex`, and of the TypeErrors for a built-in method's number of arguments
  (`dyn::check_method_args`) is in the shared runtime too: an engine adds only what reads its own
  containers. `hasattr` of a built-in value answers from CPython's `dir()` (`builtin_attribute`), and an
  attribute CPython has that is not built here is a TypeError that says so, never CPython's
  AttributeError.
- **`x op= v`** has operations of its own (`iadd` ... `ixor`; image version 23), since a list, a set or
  a dict changes in place and a class may have `__iadd__`. The checker evaluates the parts of the
  target once, in hidden variables where they are not names (`Check.once`).
- **An untyped `__exit__`** that returns values is compiled as `-> bool`, `return e` as
  `return not not e` (a with statement asks only for its truth).
- **Two opcodes** (image version 6; version 7 adds each parameter's name, kind and constant
  default, for calls with keywords, and starts each function's code on a 4-byte boundary, as a
  Cortex-M0+ needs: it has no unaligned loads, which QEMU's Cortex-M3 has): `DYN A B C + W` runs operation `W & 0xff` on the `Any`s in
  registers `B .. B+C-1`, with `W >> 8` naming a constant (an attribute's name, a format spec);
  `DYNTO A B + W type` converts. A function's record now carries its parameters', its result's
  and its yields' types, so a dynamic call converts the arguments and boxes the result.
- **Calls from dynamic code** run in a nested dispatch loop (`call_function`), as a key function
  of `sorted()` does: a call nests the C stack. `next()` on a generator `Any` is walked the same
  way.
- **`for` over an `Any` is lazy.** The operation `iter` wraps the value in a small iterator
  object (`DynIter`: the source and an index). The loop is the typed loop's `RESUME`: on a
  `DynIter` over a list it reads the element at the index (so items appended during the loop are
  seen, as in CPython); over a generator it resumes the generator in the loop's own dispatch loop,
  with no nested C stack, in a mode (`M_FORANY`) where `YIELD` boxes the value by the function's
  yield type. A str is snapshotted into a list first (its chars); a dict or a set is walked as it stands, by the
  position of its table, and one that changed size is a RuntimeError. An endless
  generator can be left with `break`; the loop borrows the generator, so `next()` after the loop
  goes on from where it stopped.

**Differences from CPython**, besides the typed modules' (SPEC.md 8.1):

- Ints were 64-bit and wrapped then, as in typed code; both are arbitrary precision now (section 5).
- A value of dynamic code crossing into an annotated parameter or field is checked there
  (CPython would not check). A `list[Any]` where a `list[int]` is expected is copied.
- `d.keys()`, `d.values()` and `d.items()` kept as a value are lists, a snapshot, where the dict's
  keys are not ints, bools or strs; a `for` over them, and `in`, use the dict itself.
- `*args` and `**kwargs` parameters, `f(*xs, **kw)` and displays with `*` and `**` work as in
  CPython, but for a call of `super().m(...)`, of a built-in exception class, of an overloaded or
  generic function with spread arguments of unknown length, which is a compile-time error. A default that is
  not a constant (`def f(x=[])`) is a module variable set where the `def` runs. For a parameter without a
  hint the function reads it (`Dynamic.defaults`), and the image says so (default kind 8, `$omitted`, an object no program can name); for
  one with a hint the image names the variable (`Def_defaults`, kind 9). Where there is no such variable (a
  `def` in a loop, a lambda), a call of a function value that leaves the parameter out is a `TypeError`.
  (This is image version 27.)
- A set of strs iterates in the order CPython gives it under the same seed (`SNAKEHEAD_HASH_SEED`, `PYTHONHASHSEED`; a board's is 0): its str hashes
  are random per run otherwise, as CPython's. Sets of None, bools, ints,
  floats and tuples iterate, print and `pop()` in CPython's order: the VM keeps CPython's table (`Objects/setobject.c`'s probing,
  resizing and merging, and CPython's hashes; a display of three or more constants merged as
  CPython's frozenset constant is).
- An operation on two literals of the wrong types (`1 + "a"`) is still a compile-time error.
- A module variable read before it is assigned holds None (CPython: `NameError`). A local
  raises `UnboundLocalError` as in CPython: it starts as a word no `Any` is, and the reads that
  Defassign finds may come before an assignment are checked (the others cost nothing). So for every
  form that binds a name: one that an except clause's `as` binds and something outside the clause
  reads is held as such an `Any` too (`Syntax.Early_names`). A local with a hint, and one of a def,
  keeps its type: a read that Defassign finds may come first tests a flag beside it (`Semantic.Unset_locals`).
  A built-in's name that the module's top gives
  another value (`tuple = int`) after a function that reads it may have run begins as the built-in.

Since the first version, these behave as CPython: chained comparisons of `Any`s; slicing, slice
assignment and `del`; tuples (displays, unpacking, `+`, `*`, comparisons); `str % x` (all of
printf's conversions); the built-ins `sorted` (stable, `key=`, `reverse=`), `sum`, `min`, `max`,
`enumerate`, `zip`, `list`, `tuple`, `dict`, `set`, `any`, `all`, `reversed`, `iter`, `range` as a
value, `round`, `divmod`, `pow`, `hex`, `oct`, `bin`, `chr`, `ord`, `hash`, `getattr`, `hasattr`,
`setattr`, `isinstance` with a tuple of types, `type(x).__name__` and `type(x) is T`; lambdas and
built-ins as values; `and`/`or` giving an operand; class attributes; `+=` on any target; a
conditional expression whose branches differ in type; dicts of any hashable keys (`1`, `1.0` and
`True` one key, tuples as keys, CPython's `TypeError` for a list, a `KeyError` holding the key);
sets; calls of function values and methods with keyword arguments and defaults (CPython's
`TypeError`s for a missing, extra or repeated argument); and attributes added after `__init__`
(an object of a class of dynamic code keeps them in one more field, a dict once one is set);
dict views (`dict_keys(['a'])`, live `len` and `in`); and `UnboundLocalError`.

**What library code asked for.** Taking modules of CPython's Lib as dynamic code (docs/stdlib-port.md,
"The dynamic tier") needed these, which both engines have now:

- **Spread arguments.** A parameter has two more kinds, 3 (`*args`, a tuple) and 4 (`**kwargs`, a
  `dict[str, Any]`), bound by both engines' `bind_args`. In the body an unannotated one is an Any
  set from a hidden parameter. A call with `*xs` or `**kw` gives its positional arguments as one
  list and those by keyword as one dict (`callmethod:m/*`, `call:/*`, `builtin:max/*`); the list
  and the dict are made by `builtin:list*01` and `builtin:kwargs*10`, whose digits tell which
  items are spread, as are the displays `[a, *xs]` and `{**d, "k": v}`.
- **`(n := v)`**, as two assignments before the value.
- **Generator expressions as values.** Each is a nested generator made where the expression is.
  The locals it reads are passed to it, so it sees the values they have there (CPython reads them
  when it runs). A nested generator in a method may read `self`, in typed code too.
- **`yield from` any iterable**: a loop over it. Nothing is sent or thrown into the iterable.
- **Methods of built-in values as values** (`add = xs.append`, `iter(xs).__next__`), and
  `hasattr()` of them, by a table of CPython's method names (`has_builtin_method`).
- **Built-in types as values**: `int`, `list`, ... are type objects (`type(x)` too), which are
  called, compared, hashed (`{int: f}`) and given to `isinstance`, alone or in a tuple held by a
  variable. `object()` makes an object of its own.
- **`is` between two Anys**: objects by identity, and None, bools, ints, floats and type objects
  by value, so `x is 1000` may be true where CPython's answer is false.
- **Objects with `__iter__` and `__next__`** in loops and built-ins, `map` and `filter` (lazy).
- **`with` on a manager known when it runs** (PEP 343). `__exit__`'s traceback argument is None.
- **`f"{x=}"`**, in typed code too.
- **Every method of str**, with CPython's checks and its keyword arguments, in one place for both
  engines (`dyn::str_call` in `runtime/src/dynamic.cpp`; `maketrans` and `translate` in
  `dynamic_str.cpp`), and `list.index` with bounds, `dict.update(k=v)`,
  `dict.fromkeys`, `reversed()` of a dict, `d | e`, `id()`.
- **An Any where a union is expected** (`str | None`): checked to be one of its members.
- **bytes and bytearray** as `Any`s: their operators, indexing, slices and assignment, methods,
  constructors, `int.from_bytes`, `to_bytes`, `fromhex`, `str.encode` and `str(b, encoding)`, with
  CPython's results and errors, in one place for both engines (`runtime/src/dynamic_bytes.cpp`; what
  walks an iterable or calls `__index__` asks the engine through `BytesHost`). A bytes is a key as
  CPython's; a loop over a bytearray reads it as it is at each step. Not yet: `b % args`,
  `bytes.maketrans`, `bytearray.resize`, `__bytes__`, memoryview. In the VM a typed bytes is an Any
  word whose type says which of the two it is (type tag 20; image version 24), so that an Any is
  checked where one is expected; both may be members of a union (`bytes | None`, what
  `dict[bytes, bytes].get(k)` gives).
- **A NamedTuple** is a tuple too, on both engines: `==`, order and hash with plain tuples (a dict key
  equal to one), `isinstance(n, tuple)`, items, slices, `len`, loops, unpacking, `+`, `*`, `in`,
  `index` and `count`, `_fields`, `_asdict()` and `_replace()`, and where typed code takes a tuple
  (the image says which class is one: version 26), and `_make` and `_fields` of the class. Not yet: a
  NamedTuple whose fields are all values in a typed module (a C++ value without a type of its own).
- **A frozen dataclass**'s fields are not set: CPython's FrozenInstanceError.
- **Typed classes reached from dynamic code on the C++ path**: a program with dynamic code gives
  every plain class a table of its names, not dynamic modules' classes alone.
- **`Base.m(self, ...)`** in a method, as `super().m(...)`.
- **Fields set in branches of `__init__`**: one set on every path is a field, declared before the
  statement; one that some paths leave out is an attribute set when it runs, as those set after
  `__init__` are, so that reading it where it was not set is CPython's AttributeError. (In a class
  of exceptions, which has no such attributes, it is a field holding None.)
- **Methods called on a type** (`dict.fromkeys(xs)`, `str.upper(s)`), and `str.maketrans`.
- **A copy of an object**, for `copy` alone: two built-ins only the standard modules see,
  `__clone__(x)`, an object of x's class with the values of its fields and its own dict of the
  attributes set later, and `__fields__(x)`, the names of the fields a deep copy goes through (the
  C++ tables leave out those of immutable types). `x.__class__` is `type(x)`.
  A typed list in a field reads as a copy (`snakehead::FieldList`, the VM's `FieldListW`) with the
  list it is of, by which `is` and `id()` compare and a change is refused; two more built-ins keep
  two fields that hold one list so: `__alias__(y, f, z, g)` gives y's field f the list of z's g,
  and `__fill__(y, f, items)` appends to the list y's f holds (made first: its items may refer to it).
  `__put__(y, f, x)` is `setattr` for the copy being made, whose class may be frozen.
  A view that shares the field's list instead is a proposal. Reading through one is close: the VM's
  operations already read lists of every storage. Writing needs the type of the element, which a
  list of references does not carry (a `list[str]` and a `list[Node]` are stored alike), so the view
  would have to hold the field's type, and typed code that narrows it to a `list[T]` compare the two.
- **A module's function as a value** is one object, made where it is first read
  (`snakehead::dyn::module_function`; the VM's `function_value`), so that `h is h`.
- **`__eq__`, `__hash__` and `__repr__` that raise** exceptions of the program's, in dynamic code.
- **`"%(name)s" % d`**, `self.x = x = {}` (one new container for several targets), `a, _, _, b = v`,
  `range()` of a step known when it runs, a loop over a tuple of several types, typed strs, lists and tuples sliced by Anys, objects
  with `__iter__` unpacked, generator functions as values, and defaults of `int | None`.
- **`s.format(...)` and `s.format_map(d)`** of a format known when it runs, class attributes read
  through the class (`C.x`, a module's `m.C.x`), and a class attribute's value that reads the ones
  before it (`b = a`).
- **`NotImplemented`**: a method that gives it leaves the operator to the other operand's
  (reflected) method. A method whose result is typed bool (`__eq__`, `__lt__`) gives false and
  tells the operators' dispatch by a flag (`snakehead::dyn::declined`).
- **The dunder methods behind built-ins**: `__int__`, `__float__`, `__round__`, `__divmod__`,
  `__pow__` of three arguments, `__format__` (with a spec made when it runs too), and `__floor__`,
  `__ceil__` and `__trunc__` for `math`'s functions; `-x` and `abs(x)` of a typed object.
- **The methods and attributes of numbers** (`as_integer_ratio()`, `is_integer()`,
  `bit_length()`, `numerator`, ...), and ints past 64 bits in `round()` and `pow()`.
- **Operators on a dynamic module's objects in typed code** (`Fraction(1, 3) + 1`): run as
  dynamic code's, the result an Any.
- **Typed lists of objects and of tuples** passed to typed code (`-> list[tuple[str, int]]`):
  copies, each item converted, on the C++ path too.
- **Dynamic values for the `Iterable` parameters of a typed standard module** (`itertools`): a list
  of their items made at the call, so an endless iterator does not end there.

**Checks.** `tests/vm/cases/dynamic_basics.py` (arithmetic, strs, lists, dicts, a class,
isinstance, exceptions caught by class, f-strings), `dynamic_objects.py` (dunder methods,
inheritance, bound methods, generators, function values, annotated functions in the same file),
`dynamic_uncaught.py` (the traceback and exit status), `dynamic_generators.py` (an endless
generator left with `break`, a generator over a generator, `next()` after a `for`, a list grown
inside its own loop, strs, dicts, `for ... else`), `dynamic_sequences.py` (slices, tuples,
chained comparisons), `dynamic_builtins.py`, `dynamic_classes.py` (`and`/`or`, class attributes),
`dynamic_dicts.py`, `dynamic_sets.py` (CPython's orders, and a run of 400 random set operations
as CPython 3.14 runs them), `dynamic_spread.py` and `dynamic_values.py` (what library code asked
for, above), `dynamic_frozenset.py`, `dynamic_numbers.py` (operators, numbers), `dynamic_cycles.py` (containers that hold themselves), `dynamic_library.py` (branches of `__init__`, methods of types, `itertools`), `dynamic_calls.py` (keywords, defaults, their errors, attributes
added later, `UnboundLocalError`), `dynamic_compat_*.py` (what running CPython's own tests found:
[cpython-survey.md](../cpython-survey.md)), and the REPL's transcript
(`tests/vm/repl.txt`, now run as dynamic code), all as CPython 3.14 on shvm, a debug build with a
128 KiB arena, QEMU's Cortex-M3 and the POSIX simulator. The corpus is unchanged (59 programs,
all as CPython). Text: Pico 436,840 B (+69 KB; the lazy `for` added 0.8 KB, the built-ins, dicts
of any keys, sets, views and keyword calls about 44 KB).

**Fast paths.** A `DYN` instruction first tries a short path in the interpreter, before it calls
the shared runtime (`dyn_fast` in `runtime/vm/vm.cpp`). It looks only at the operands' NaN-box
tags:

- `+`, `-`, `*`, `//`, `%`, `/`, the comparisons, unary `-`, `+`, `abs()` and truth on two int48s
  (`/` as a double division: both are exact doubles, and IEEE's rounding is CPython's);
- the same arithmetic on two floats, or a float and an int48 (exact as a double, so its
  comparisons are CPython's);
- truth of `None` and of bools;
- `x[i]` of a list or a tuple by an int48 within its bounds;
- `o.name` and `o.name = v` of a script class's field (a store only into a field of type Any).

Anything else falls through to the shared runtime: an overflow, a big int, a zero divisor (so
the error is the runtime's), an index out of range, strs and other objects.

**Calls in the loop.** A method call of a script class's object, or a call of a function value
(a closure, a bound method), with every argument by position and each parameter typed, is
done by the dispatch loop itself. The parameters left out get their constant defaults (None, a
bool, an int, a float, a str), written after the arguments; a closure's captures are copied
after its parameters and a bound method's object put first, as `CALLF` does. The arguments are
converted in their window, the callee's frame is pushed as a typed call's is, and its `RET`
boxes the result by the function's return type (a frame's mode `M_BOXRET`; none where the type
is Any). No C++ recursion is left on such a call, so a deep recursion of dynamic code raises
`RecursionError` at the VM's frame limit, as typed code does, instead of using the C stack
(open point 13). A loop calling a function with a default, a closure and a bound method a
million times took 0.17 s before and 0.08 s after (CPython 3.14: 0.12 s).

Calls with keywords are made in the loop too (`dyn_bind_kw`): the arguments are bound to the
parameters by name as CPython binds them (`bind_args`, its TypeErrors), converted, and written
into the window, and the frame is pushed as above. They went through the shared runtime, which
enters the loop again from C++, and each level took 1,704 bytes of C stack on QEMU's Cortex-M3
(the loop's frame 480, `dyn_exec`'s 496, a host entry's record 272, which a nested loop has no more,
`dyn_call`'s 256, ...). With the VM's 64 frames that is more than the task's 16 KiB: a recursion of 80 such
calls hung QEMU, with 4 KiB it took a hard fault. It now ends in `RecursionError` at the 64th
frame, as positional calls do.

What still enters the loop again from C++ (a native's callback: `key=`, `sorted`'s, `map`'s;
`next()` of a generator from a native; `__init__` of a class called through a type object)
checks the C stack first. A board's FreeRTOS port tells how much of the program task's stack is
left (`snakehead_stack_left`, runtime/mcu/freertos), and below 3 KiB
(`SNAKEHEAD_VM_C_STACK_MARGIN`) the call raises `RecursionError`, as CPython does at its C
recursion limit, instead of overflowing the stack. A recursion through a `key=` callback
reaches between 5 and 10 levels in QEMU's 16 KiB task (CPython: hundreds), fewer than 5 in a
12 KiB one (the Pico's); a deeper one needs a bigger task stack
(`SNAKEHEAD_TASK_STACK_WORDS`). A desktop's thread stack outlasts the VM's frames, and has no
such check.

All of `tests/vm/cases` (29 programs then; `dynamic_calls.py` with a recursion of 50 keyword calls)
now give on QEMU's Cortex-M3 what they give on shvm. Running them there found that a board's
C library, newlib-nano, prints neither `%zu` nor `%lld`: "at index zu", "of size ld", and after
a `%zu` the arguments that follow it read from the wrong place (a codec error's reason came out
as bytes of the stack). The runtime's messages now format with `%lu` and `%ld`.

**`DYN2` and constants.** An operation of two operands (the arithmetic, the comparisons, `in`,
`x[i]`, `o.name = v`) reads them where they are, as a typed instruction does, instead of moving
them into a window first: `DYN2 A B C` with the operation in its word. A literal int, float or
bool that dynamic code uses as an Any is a constant of its Any word, made by the compiler, not
boxed by `BOX` each time it runs.

**Caches and quickening.** What an instruction that reads a name (a method call, an attribute)
learnt of the class it last met, the field's index or the method and how to call it, is kept
either in a table of 256 entries by instruction and class (`--caches on`), or, where the code
is in RAM and `--quicken on`, in a slot of the instruction's own: the `DYN` is rewritten in place
at its first run into a `QDYN` whose word is the slot's index (`quicken` in
`runtime/vm/dynamic.inc`). A slot is 24 bytes on the RP2040 (and the allocation's header), one
per such instruction that has run; the tables take 10 KiB there (fields 3 KiB, dynamic code's
methods 4 KiB, `CALLM`'s 3 KiB), whatever the program. With neither, the name is looked up each time (a linear search of the
class's names). The tag checks above keep no state: they are their own guard. The options and
their profiles are in section 6 and docs/build.md.

Measured on desktop, against `dynbench.py`. That is a dynamic file with a `while` loop of int
and float arithmetic (2,000,000 rounds), and a loop over objects whose class has two fields and
two methods (500,000 rounds). The figures are seconds, the best of seven runs:

| | arithmetic | objects |
|---|---|---|
| first fast paths | 0.22 | 0.09 |
| now, `desktop` profile | 0.118 | 0.048 |
| now, `mcu` profile (no caches, no quickening) | 0.113 | 0.055 |
| now, `mcu-fast` profile (quickened, no caches) | 0.126 | 0.049 |
| CPython 3.14 | 0.168 | 0.051 |

The arithmetic is faster than CPython's by about a third, and the objects' loop by a few per
cent. Each step's share: the constants made at compile time (arithmetic 0.196 to 0.155), mixed
int and float on the fast path (to 0.136), `DYN2` (to 0.12); calls in the loop (objects 0.075 to
0.058), fields by index (to 0.054), the call's flags kept with its method (to 0.046). The
`mcu` profile's arithmetic is faster than `desktop`'s on this machine because its dispatch
loop is smaller (no cache and no quickening code in `DYN`); the objects' loop pays for the
lookups by name. On QEMU's Cortex-M3, running the same file with 100 times fewer rounds from a
program image linked into flash (`runtime/mcu/build.py --vm PROGRAM`): `mcu` 0.050 s and 0.028 s,
`mcu-fast` 0.051 s and 0.020 s. QEMU does not model the RP2040's XIP cache, so `--hot-sram` is
measured only on the board (open point 4).

### 9.9 The corpus on the mini collector; `with`, sets and fixed widths in the VM

**The corpus in a small arena.** `tests/corpus_test.py --gc-mini[=BYTES]` builds every program
with the mini collector in an arena of BYTES (default 256 KiB, which leaves 242,688 B usable)
into its own build directory. Two programs are not run: `poison` (it reads a freed object
through a pointer with no root, which a conservative collector keeps by design) and
`reflect_gc` (it counts the precise collector's collections). Two needed a larger arena then, and their
row says so when the collector reports that an allocation failed: `jobs_many` (512 KiB) and
`vm_dynamic_sets` (384 KiB; 157 KiB live, the free space in blocks under 4 KiB: the
fragmentation of open point 11). On Linux, `SNAKEHEAD_GC_MINI_STRESS=N` collects before every
N-th allocation, and `SNAKEHEAD_GC_MINI_REPORT` prints the collector's figures at exit. With
stress 1 the corpus costs only a few times its run time (aobench: 5 ms to 11 ms).

The runs found four bugs, now fixed:

- **`list.sort(key=)` lost its keys** under stress: the sort's buffers of keys (`Buffer`s set
  aside in a `HeapVec` no object owns) were not traced. With the mini collector a `Buffer` is
  now traced word by word (`mini::scan_block`), as a conservative root is. Replaced since by a
  heap object that holds both buffers and traces them precisely (moving_gc.md, section 4.3).
- **False retention by a traceback's frame.** `report.cpp` read a frame's pcs past the end of
  its object (`this + 1`) when the frame had none, which is the next block of the arena: a
  generator stayed alive through it.
- **Stale words in freed C heap blocks.** The C heap is a root (hostmalloc on Linux); a block it
  frees is now cleared, so an old pointer in it keeps nothing alive.
- **`generator_dropped` on the C++ path** (the old open point 7): the stack below the current
  frame is cleared (`scrub_stack`, 16 KiB; 1 KiB on a microcontroller) before each collection of
  `close_suspended_generators`, as the VM does. The VM also clears a dropped generator's
  registers once it is closed.

With these, the C++ corpus at 256 KiB, with and without stress 1, matches CPython except
`shadow_math` (this machine's CPython, as with the default collector). The VM's tests and
corpus run the same with a 256 KiB arena and stress 1.

**`with` in the VM.** `__enter__`, the `as` target, and `__exit__(None, None, None)` on the way
out by the end of the body, `return`, `break` or `continue` (the exits go through the same
cleanup list as `finally`). An exception calls `__exit__(e, e, e)` and re-raises unless a
`bool` result is true. Also added: a
bare `raise` in an `except` clause, `close()` through `yield from` (the delegate is closed
first), and functions' qualified names (`f.<locals>.g`, `C.m`) in reprs and errors: image
version 8 carries a function's qualname after its shown name. Version 9 adds the type of the
tuples `NEWTUP` and `DITEMS` make, for the collector (moving_gc.md, 4.5).

**Typed sets.** A `set[T]` is a set of dynamic code (section 9.8): its elements are boxed on
the way in, and come out through `sorted()`, which converts the list back to `list[T]`
(`DYNTO`). Displays, `set()`, `set(xs)`, `len`, `in`, `|` `&` `-` `^`, `==`, the methods, and
`s op= t` in place (the native `set.inplace`, so an alias sees the change) map to the dynamic
operations. Frozensets came later (section 9.12).

**Fixed-width types.** `i8` ... `u32` and `i64` live in int registers, sign- or zero-extended;
`f32` and `f64` in float registers, `f32(x)` rounded through a float (an `OverflowError` beyond
its range, checked when the program runs). Arithmetic on a fixed-width integer, unary `-`
and `~`, and `wrap_*()` go through one native, `fixed.op` (operation and width in its third
argument), which calls the C++ path's `snakehead::fixed_add<T>` and the rest: the same wrapping,
floor division and shifts. `u64`, which above 2**63 - 1 needs its own reads, prints and
comparisons, came later (section 9.12). `tests/vm/cases/fixed_width.py` and `typed_sets.py` run as CPython runs them;
the VM corpus is 73 programs (from 62), all as CPython, also on a 256 KiB arena with stress 1
and with the REPL's transcript on QEMU's Cortex-M3. Text: Pico 440,112 B (+3 KB).

### 9.10 The VM's model widened: exceptions' args, the exception being handled, unions, generics

**Exceptions keep their args as the C++ path does.** An exception made with arguments
(`ValueError("bad", 3)`, a script class without `__init__`, `super().__init__(a, b)`, a class
whose `__init__` takes positional arguments) gets a tuple of the shared runtime's `Any`s in
`BaseException::args_`, through the native `exc.setargs` (each register converted by
`to_any`). `str(e)`, `repr(e)` and `SystemExit`'s status then come from the runtime's own functions.
`sys.exit(code)` is `exc.system_exit`, and an uncaught `SystemExit`
ends a program with its code. `raise e from c` is `exc.with_cause`; `__cause__`, `__context__`
and `__suppress_context__` are natives that read the fields.

**The exception being handled.** The VM keeps the runtime's `handling` (`sys.exception()`) as
the C++ path does. An except clause's body, a `finally` run with an exception in flight and an
`__exit__` called with one run between `exc.enter` (which gives back what was handled before)
and `exc.leave`. The compiler leaves through `exc.leave` at the body's end, on a `return`,
`break` or `continue` (one more kind of cleanup, beside `finally`), and on an exception (a
handler around the body, which raises it on). A generator keeps the exception it handles across
its suspensions (`GenObj::exc`) and its resumer's while it runs (`caller_exc`). What is thrown
into it gets its own exception as context, never the resumer's. So a later exception's
`__context__` is set where CPython sets it. A bare `raise` anywhere raises what is handled, or
`RuntimeError`. `RERAISE` adds no traceback entry for the frame it is in, as CPython adds none.

**Generators.** `throw()` reaches the generator a `yield from` delegates to: RESUME's mode 7
throws into it and goes on as a `for` step. A generator whose send type cannot hold None checks
each resumption: `next()` or a `for` loop resuming `x = yield v` raises the C++ path's
`TypeError` (`gen.check_sent`). A `yield from` passes on whether its own resumption sent None
(bit 7 of the mode word), and whether what it was sent is an `Any` (bit 8, and 2 in the C of its `YIELD`, as in that of any
`x = yield v` whose `x` is one): a generator that wants another type converts it. In dynamic code `yield from x` of an `Any`
runs `iter(x)` in the generator itself, as a typed one, where it is a generator whose three types are `Any`
(`builtin:delegates`); another iterator goes through `delegate_` (`stdlib/_dyn_builtins.py`), which walks it, or does what PEP 380
writes out where it has a `send()`, a `throw()` or a `close()`. (The loop is not written into the generator: with it the C++
object is past the heap's 256 bytes for a small one, and making it takes four times as long.)

**Unions are `Any`s** (section 4.4). Their members may be int, float, bool, None, str, lists,
dicts and objects. Members an `Any` cannot tell apart from another (an enum's int, a
fixed-width int, a type variable) or holds converted (a tuple) were refused at first; type arguments,
tuples and enums came later (section 9.12), but for a Flag and a fixed-width int. This covers
`Optional[int]` and the other optionals of a scalar, which had no word for None before.

**Generic functions are compiled per instance**, as C++ instantiates a template.
`Generic (f, tys)` asks for `f[tys]`, compiled before the image is written, with the type
parameters standing for the arguments (`tsubst`, which `base_ty` and `type_index` read). A
constrained generic's combination is the checker's own instance (`Hir.func.mono`). A closure
in an instance is an instance too. Generic methods are called by their instance's link and
have no vtable slot. Generic classes came next (section 9.11): their objects need a class per
instance, since a field of type `T` is traced by its type.

**Costs in test mode.** With `SNAKEHEAD_GC_MINI_MOVE=1` every collection compacts and poisons
what is left free. The free tail is now poisoned only up to where blocks were allocated since
it last was (`dirty_end`), and bitmap ranges are cleared a word at a time. With stress 7,
`init_raises_midway` went from over 60 s to 31 s.

The VM corpus is 109 programs (from 73), all as CPython, with stress 7 and compaction.

### 9.11 Toward the whole language: generic classes, enums, the built-ins' long tail

**Generic classes** are a class per instance. `Box[int]` is its own VM class (link
`mod.Box[int]`), its methods and its dataclass `__init__` compiled with the type parameters
standing for the arguments (`in_instance`), as C++ instantiates a class template; so a field of
type `T` is traced by its type. An instance is asked for where something names it (`inst`,
`request_class`) and compiled before the image is written. A method call names the method of
the receiver's instance (`mlink`), a generic method of a generic class gets both bindings, and
a constrained class's method is the checker's combination (`Hir.meth.mmono`). A Protocol's
method called on a type parameter it bounds is the method of the class the parameter stands for.
The image writes each class after its base.

**Enums are a type of their own** (`T_ENUM`): its name and its members' names and values, in
the type table. A member is still an int (its position), so lists and dict keys stay ints, but
printing, `repr`, truth and equality are CPython's (`<Kind.TOOL: 1>`, an `IntEnum`'s `str()` its
value). `e.name`, `e.value`, `Kind(v)`, `Kind[name]` and `for k in Kind` are natives that read the
type. Flags, an enum's own `__str__` and members boxed as an `Any` came later (section 9.12).

**Dataclasses** write the fields their generated `__repr__` shows and `__eq__` compares as
indices into the class record (image version 12): `field(repr=False)` and `compare=False` are
honoured, and a plain subclass of a dataclass inherits them. `InitVar`s reach `__post_init__`.
A frozen dataclass (a value struct on the C++ path) is an object in the VM, which is CPython's
model anyway.

**Comparisons.** `ORD` gives -1, 0 or 1 for tuples, lists and `tuple[T, ...]` of orderable
items, which `sort`, `sorted`, `min` and `max` (with or without `key=`) use for such elements.
The VM sorts with the runtime's `listsort` (CPython's algorithm), so a list with a NaN ends in
CPython's order. A user `__eq__` is asked as CPython asks it (the right operand first when its
class is a proper subclass), dicts compare by value, and `in`, `index`, `count` and `remove`
use the same equality (`LFIND`).

**More of the language.** `tuple[T, ...]` is a list-backed type (`T_TUPOF`). Dicts with other
keys are dynamic code's dicts. The iteration built-ins `iter`, `reversed`, `map`, `zip`,
`enumerate` and `filter` are bytecode generators the compiler writes (hidden from tracebacks). A
generator's return value is its `StopIteration`'s, and a `StopIteration` leaving a generator
becomes `RuntimeError` (PEP 479) while the VM unwinds. A field narrowed by `isinstance()` is
checked when read again (`narrowed`, the C++ path's errors). `xs += ys` and `xs *= n` change a
list in place. Steps in slices, `str.find(x, start, end)` and its family, `str.splitlines`,
`swapcase`, the `math` functions, `format(x, spec)` of ints and floats, `object.__format__`,
`int(s, base)`, `dict.setdefault` and `sys.argv` (shvm's arguments) are natives.

The VM corpus is 200 programs of 313 (from 141), all as CPython.

### 9.12 Reflection and fields that may not be set

`vars()`, `getattr()`, `setattr()` and `hasattr()` with computed names are natives that read the class
record, as the C++ path's member tables do (SPEC.md 4.3). The record says whether the class is
closed (an absent name is CPython's answer: `False`, the default or `AttributeError`; otherwise a
`TypeError` says it cannot be answered), whether it has slots (`vars()` is a `TypeError`), the
order `vars()` lists its fields in where every object has all of them, and its other members
by name (methods, ClassVars, InitVars). `getattr()` of a method gives the bound method, as
CPython does. `setattr()` checks the value against the field's type.

A field that may be read before it is set (a skipped `super().__init__()`, a late field;
`Semantic.Unset`) works as on the C++ path, but each object keeps the record itself. An object of
a class with such fields, or of a class below one, has two hidden fields:

- `<set>`: one bit per field, 60 to an int word, with as many words as the class needs;
- `<order>`: a `list[int]` of field indices, in the order the object first set them.

`SETFS` is the field write the compiler emits wherever the object may be such a one. It sets the
bit and appends the index the first time. `GETFC` is the checked read: CPython's `AttributeError`
where the bit is clear, unless the class has a constant class default, which the class record
also lists. The `hasattr()` the checker proves needs a test reads the bit, and `vars()` follows
`<order>`. A dataclass's `init=False` field with a default is a class attribute, which `__init__`
leaves unset, and the generated `__repr__` and `__eq__` raise where they reach a field not set (`__eq__`
compares field by field, as 3.13's does). Writes through a Protocol type parameter go to the
bound class's field.

Fixes found on the way: a float `/`, `//`, `%` or `**` that raised left its exception pending past
the `try` around it, and a `for` loop over a dict now raises CPython's `RuntimeError` when the dict
changes size.

More built-ins that are natives over the shared runtime's code: `hash()`, `id()`, `pow(b, e, m)`,
`round(x, n)`, the `math` and `time` functions, `%`-formatting's parts, `format()` of a str or a bool,
`min()` and `max()` with `default=` or with `key=` over several arguments, `str.partition()`,
`str.split()` on whitespace, `startswith()` and `endswith()` of a tuple, slice assignment and
deletion, `math.fsum()` of ints, and exceptions' notes. `x in (a, b)` compares with each item in
turn, `dict.copy()`, `dict.update()` and `{**d}` keep the dict's kind, and a union's member may be
a type argument (itself a union, or a reference or None) or a typed list, which the read checks
against the list's element kind. A `u64` is an int that is masked as the C++ path's `uint64_t` is.

`list.sort(key=...)` empties the list while the keys are computed, as CPython's does: a key that
changes the list gets `ValueError: list modified during sort`, and a key that raises puts the list
back as it was. A key's call leaves its exception pending (`call_value_pending`), so the list is
put back before the exception goes on.

Later in the same stretch: a value dataclass's operator calls its method; a closure's read of
a local assigned after it was made tests the local's flag (CPython's `NameError`); an
`__exit__`'s `exc_type.__name__` and `print(exc_type)` read the exception the VM passes as the
type; `snakehead.types.narrow()` of a union or of an object to a subclass is `UNBOX`'s check;
`min()` and `max()` of lists or tuples compare them in order; `str.maketrans()` and
`str.translate()` are natives over the VM's dicts of int keys; and `t[i]` of a tuple of one item
type takes an index known when it runs.

A Flag is its value in a register (its bits, where another enum's member is its position), and
its type in the image is an enum's (`T_ENUM`, flag bit 32, IntFlag bit 64), so that it prints as
CPython's does (`Perm.R|W`, `<Perm.R|W: 3>`, an IntFlag's `str()` its value). `~`, `len()`,
iteration, `Flag(value)` (CPython's `ValueError` with the bits it was given and allowed) and
`.name` are natives over the members' values. A frozen dataclass's generated `__hash__` hashes
its eq fields as a tuple of them would, so it can be a set's element or a dict's key of dynamic
code, and a dataclass with a generated `__eq__` and no `__hash__` is unhashable, as in CPython.
Dynamic code's `==` compares big ints as they are.

An enum's own `__str__` and `__repr__` are its type's too (image version 14: two funcrefs after the
members), so printing one calls it; `x in flags` tests the bits.

Ordering compares (`<`, `<=`, `>`, `>=` of tuples, lists and ordered dataclasses) go through one
ORD instruction whose extra word carries the operator beside the type: a three-way compare that
answers "unordered" for a NaN lets `<=` be False where CPython's is, rather than reading it as
not-greater. A TypedDict carries one more field, "<keys>": the list of the fields it has, in
the order they were added (the C++ path's KeyOrder), which `in`, len(), `del` and a key not
required read and write, and which its repr and == follow, as a dict's.

A frozenset is a set of dynamic code of another class: the same table, its operations' results
a frozenset where the left operand is one, and hashable (CPython's frozenset_hash over its
entries). A str hashes as CPython's (the C++ path's hash_str), so under one seed a set
of strs walks in CPython's order. `d |= e` of a dict updates it in place, and `x.f op= v` of a
set, a list or a dict stores the object it read back, as CPython does even where v rebinds
the field.

Jobs (SPEC.md 5.3) run at their submit, on the caller's thread, as the C++ path's deterministic
mode (SNAKEHEAD_MAX_WORKERS=0) runs them: submit() calls the function inside a handler that
keeps its value, or the exception that left it, in the Future (an object of three words, its
value marked conservatively), and result() gives it back or raises it again, each time. An
executor is one word, set by shutdown(): a submit after it is CPython's RuntimeError. Their
arguments are sendable values, immutable, so passing them as they are is the same as copying
them; a job reaches nothing of its caller's, so running it at once is unobservable but for
what it prints, which comes in submit order (vm_test runs CPython with a program's `# env:`
line, as corpus_test does).

bytes and bytearray are the shared runtime's objects, held as Any words (any_text, any_equal and
hash_of know them): natives over the C++ classes' own methods, so a slice, a codec error or a
size past CPython's check raises what the C++ path's does; a literal is its hex in the constant
pool. UnicodeError and its two subclasses are built-in classes whose attributes the runtime's
accessors read. A for loop or an iter() over a typed dict (or a view of one) walks it by
position, as CPython's dictiter: a change of its size, or of its keys at the same size, is the
RuntimeError CPython raises. A dataclass's repr guards against recursion with the shared
runtime's repr_guard ("..." for an object already being printed).

A view of a typed dict kept as a value (`ks = d.keys()`) is live, as CPython's: an object of
one word, the dict, whose type (T_VIEW) says which view it is, so len(), `in`, its repr and its
truth read the dict as it is now, and a for loop, iter() or reversed() over it walks the dict
by position (a change of its size the RuntimeError). Where a function takes an iterable
(sorted(), zip(), list(), ...) the compiler gives it the view's elements as a list; == of a
keys or items view and the set operators compare and combine it as a set, a values view
equal only to itself.

An `Enum` that dynamic code defines is an ordinary class (`Dynamic.enums`, `stdlib/_enum.py`): its
members are objects held as class attributes, and its `__members__`, a dict of them by name, is what
both runtimes read where the class itself is iterated, indexed, called, asked for its length or tested
with `in` (`enum_members`). What follows is about typed code's Enums, values of the compiler's own.

How the two kinds meet (`Semantic.Enum_twins`). Typed code that imports an Enum of a dynamic module has
the class itself, and its members are the same objects. The other way round there are two
representations, a position in typed code and an object in dynamic code, and one member has to be one
object there (`is`, a dict's key, `match` on `E.X`, also after a way there and back, in another module and
in another image of a REPL's session). So a typed module that dynamic code imports, or that a module it
imports does, has a **twin** beside it: a module of dynamic code the compiler makes, with a class of the
dynamic kind for each of its `Enum`s, `IntEnum`s and `StrEnum`s: the members in order with their values,
and methods that call the typed ones. In dynamic code the name `shapes.Color` is the twin's class
(`Syntax.Twins` rewrites the imports), so that isinstance, iteration, `E(value)`, `E["NAME"]`, aliases and
auto() are those of dynamic code's Enums. The twin's top gives the runtime its members by position
(`builtin:enum_twin`), and what makes an Any of a typed value or reads one as typed (an argument, a
result, a field, an item of a list or a tuple, by the checker's conversions, a class table's or a function
value's) turns a position into the object and back: `enum_twin_position` in the VM, `box()` and
`to_enum` on the C++ path (an Enum with a twin has an `enum_twin_` with its name beside it). Where a value
is known to be typed code's Enum in dynamic code, it becomes the object at once (`Check.twinned`).

The HIR has nothing for it: the twin is a module like any other. The image's record of an Enum has one
word more, the name its members are known by (image version 27). A crossing costs about 20 ns into typed
code on both paths (the object's class and its `_sort_order_` are read) and nothing measurable out of it.
An Enum has no twin where it is a Flag, of a standard module, or of a module still being imported (an
import cycle): there an unhinted name does not hold its member, and an error says so. Pickling is left out.

An `IntEnum`'s member of dynamic code is an object whose operators work on its value (`stdlib/_enum.py`),
and which the runtimes take where an int is expected: isinstance(x, int), an int parameter, an index,
`%d` (`enum_prim`); a `StrEnum`'s in the same way for a str.

An enum's member held as an Any (a set of members, a union with an enum, a dict of dynamic
code's values) is an object of its type and position, made where it is boxed: equal to a
member of its type at its position (an IntEnum's or a StrEnum's also to its value), hashed as
CPython's (Enum.__hash__ is its name's; an IntEnum's or a StrEnum's its value's) and shown as
the member; unboxing it checks its type. A tuple in a union is boxed as a tuple of Anys and
read out as a typed copy (DYNTO's rules). SystemExit.code, random.seed()/random(),
third_party_notices(), a NamedTuple's fields as a tuple and its hash come from the shared
runtime.

A union with a member that holds a typed dict or a tuple of one (`dict[str, int] | None`) names its
members' types in the image (type tag 18; image version 22): the dict's entries are typed words,
which `==` and the text of the union read by the type of the member the value is of. A
member read out of the union checks the dict's storage (its keys strs, or ints), and `isinstance`
of a member held as an Any whatever its type (a set, a frozenset, a dict of objects) tests its kind
(type tag 19).

A bytes literal is a constant of the image (constant tag 3, image version 26): its object is made
when the image is loaded, as a str's.

A traceback is a value: `e.__traceback__`, `with_traceback()`, the `tb_*` attributes and the
traceback module read the shared runtime's entries of the exception (natives over
exception_traceback_read and the `tb.*` accessors), and an `__exit__` gets the exception's
traceback as its third argument. Image version 15 adds the source lines a traceback can show
(file, line, text) after the entry, which the loader gives the shared runtime
(add_source_line), so FrameSummary.line and format_exception read the program's text without
the file. An exception class's own `__str__` is registered with the runtime
(register_exception_str), so a report and the traceback module print it as CPython does. An int literal too large
for 64 bits is a constant string the VM parses (PARSEI) into a big int; an overloaded
function's result narrows as the C++ path narrows it.

A type object (`type(x)`, a class or a built-in type named as a value, an `__exit__`'s
exc_type, a `type[BaseException]` field) is a word holding its descriptor's address (type
tag T_TYPE, no heap object: the collector skips it): a script class's from its classref, a
built-in type's static one, an enum's made once per image and type. Its `__name__`,
`__qualname__`, `__module__`, text and issubclass() are the shared runtime's on the
descriptor; `is` and `==` compare the words.

A value stored as a Protocol is the object itself, not the C++ path's wrapper (P_of[T]): a
method called on it is the one its class has by that name (CALLM, found once per instruction
and class), and a field read or written through it is found by name (attr.get, attr.set; a
field that may not be set raises CPython's AttributeError). A Protocol parameter bound to one
class (a template of it) still calls that class's methods directly.

A class pattern on a field that may not be set compiles as the C++ path's (the checker's
hasattr() test first). setattr() of a frozen dataclass (or of a class below one: flag 64 of the
class's record) raises FrozenInstanceError before anything else, as its __setattr__ does. A
constrained generic's combination is found by the arguments of its constrained type parameters
only (a constrained class's, then the method's own), the unconstrained ones staying parameters
of the instance.

reflect.set() checks as the C++ path's: a frozen class, a dunder name, a member that is not a
field, a field with no class-body annotation, then the value's type (dyn_to), each with
CPython's or the C++ path's error; a fixed-width field wraps the int to its width, an f32 field
rounds through float and raises OverflowError past its range. These facts are the class's
record's since image version 16 (flag 128, written only when the program reflects: per field a
width code and whether it is annotated). getattr() of a ClassVar or of an InitVar with a
constant default gives that constant (the members record carries it, with its type). A u64
literal past 2**63-1 is loaded as text and parsed (PARSEI), as the word cannot hold it.

reflect.fields() and dataclasses.fields() make their records (reflect.FieldInfo,
dataclasses.Field) as objects of two classes the image carries where the program lists fields,
from the class's record (image version 17): per field its reflect.Kind, whether it may be None
and whether reflection reads it by name only from step 2 on; then the list fields() gives (the
nearest dataclass's fields), each with its field() options, its Annotated extras and its
metadata as constants (a value struct's as its class and its fields' constants, made anew at
each reading). reflect.tag() and reflect.tags() pick the extras of exactly the type asked for;
reflect.get() and get_optional() check and convert as reflect.cpp's get_status.
reflect.get_list() and get_dict() (reflection's step 2) give the field's own list or dict where
its declared type, without `| None`, is the one asked for: the record carries, per field, that
type's text for a list or dict field (image version 19), since the VM's types would take an
Enum's or an `i32`'s list for an int's.

A `yield`'s or a `yield from`'s value that goes into a global or into a variable a closure
captures is received in a temporary and stored where the variable lives (SETG, or its cell).

The VM corpus is all 314 programs, all as CPython.

### 9.13 Host calls

A program that calls a host's C++ function (a `.pyi` stub's function, `extern` on the HIR) runs
on a shvm built for it. `snakehead run prog.py` (or `build --vm -X host-glue`) writes, beside the image, `prog.host.cpp`: one
native per host function the program calls, each reading its arguments' words, calling the
function as the C++ path's code would call it (the same lowering, `Lexpr.host_call`, and the same
emitter), and writing the result's word; then a table, `snakehead_vm_host_natives[]`, of the
natives by name. The image calls each through `CALLN` with the native `host:<C++ name>`, which
the loader resolves in that table (a field of `linked`, `runtime/vm/linked.cpp`, which a shvm
without hosts has null: an image calling a host is refused at load). `--run` builds that shvm (`runtime/vm/build.py --host-glue`)
with the project's host sources, include directories and defines, into `<image>.shvm/`. The
runtime's objects are shared between such builds (`build/vm/`), so a second program's shvm
compiles only its glue and its hosts.

A host given as C++ modules (`.cppm`) is built with the runtime as a module as well (`cxx-modules = true`:
the runtime's `snakehead` module, its implementation units, and the VM importing it); the VM
itself compiles both ways, its containers' tracing being an overload found by ADL rather than a
specialization of the runtime's templates. Conversions between words and the host's parameter
types are `runtime/vm/vm_host.hpp`'s: `int` (with the C++ path's range check: OverflowError),
`float`, `bool`, `str`, the fixed widths, `None` as a result, and a host class's pointer.

Host classes go through the glue as well: a constructor (`host:new:<class>`, `snakehead::make`
with the constructor's parameters as the C++ path passes them), a method (`host:m:<method>`, the
receiver first; a container's `o[i]`, which tests the index before it calls `at`, is `host:i:<method>`; a property's getter and setter are methods, the setter's fault raised as the
host reported it, a virtual method called through `host_method_virtual`) and a field of a value
type (`host:get:` and `host:set:<class>.<field>`; `o.f op= v` reads, computes and writes, the
object evaluated once). A host's object is a register of `Any` words: the pointer itself, traced
by the collector through the host's own collector type (stubgen's `trace_output`, which the shvm
build compiles with the hosts).

A script class deriving from a host class (`class Loud(Hook)`) is a C++ class of the glue,
`snkvm_<class>`, derived from the host's: the host's fields first, as the host lays them out, then
one word per script field (`vm_fields`). Each virtual method of the host that the script class
overrides is a C++ override that converts its arguments to words and calls the script's method by
name (`snakehead::vm::call_method`), so the host calling `fire()` on a `Hook*` reaches the script.
The glue's class has its own collector type, which traces the host's fields (`trace_base`) and the
script's (`snakehead::vm::trace_script_fields`, by the VM class's field types), and the loader
takes its type and the offset of its words from the glue's table (`hostsub:<class>`). Making one
calls the host's constructor through the glue (`snakehead::make`), then gives the object the VM
class's type (`adopt`) and runs the script's `__init__`; `super().__init__(...)` there is the host
class's `init`. The host's methods are called through their natives, so the VM class's vtable has
slots for the script's methods only. A generic script class over a host class is refused. With
clang 18, the units that import a host's C++ module (the glue, a driver) are compiled `-O0`:
optimizing, clang 18 defines a module class's vtable in each unit that constructs one, and the
link finds two definitions (clang 19 emits it in the module's unit only).

A host's exception classes are classes of the shvm too: the glue's
`snakehead_vm_host_classes[]` gives each its name, its base and a function making one, and the
loader resolves a class `host:<name>` there, so a script raises a host's exception, catches one a
host function raised, and derives its own classes from one. A script class that derives from a host exception
with fields of its own is refused at load: the VM's exception object has the base `Exception`'s fields only.

**Embedding.** A project built with `main = "driver.cpp"` in `[host]` is the host's own program calling
the script: its driver calls the script's functions as the C++ path's driver would
(`import snk.<module>;` then `snk::<module>::f(...)`). `snakehead run` writes that module,
`<image>.entry.cppm`: one wrapper per function of plain types (no generic, generator or host
function), each converting its arguments to words and calling `snakehead::vm::call("module.f",
words, n)`. The image's bytes are linked into the glue (`snakehead_vm_program`), and the driver
replaces the shvm's `main`: the first `call` loads the image and runs its top level, then each
call finds the function by name, checks its arity and runs it on the VM. The program needs no
image file and no `shvm` command line. A generator function is a class there, as on the C++ path:
the driver makes it (`snakehead::make<snk::mod::g>(args...)`), which calls the function in the VM
for its generator, and resumes it with `next(out)` (`vm_host.hpp`'s `VmGenerator`, which a
coroutine's wrapper is too). A class of the module the driver names (`snk::mod::State*`, held in a
Handle and passed back) is an opaque type derived from `snakehead::Object`, as the VM's objects
are. A generator the driver drops is closed by the VM when the driver's collection hands it over
(`snakehead::set_generator_closer`: the runtime's close of a dropped generator calls the VM's for
its objects). The mini collector has no incremental mark (but for a trial, [mini-steps.md](mini-steps.md)): in the collector's test mode, a host's
`collect_step()` collects whole every 64 steps, so a driver testing its steps sees collections.
A call on a continuation line of its statement is reported on its own line, and an `__exit__`'s
error on the `with`'s, as CPython's traceback does.

**Coroutines.** An `async def` is a VM generator: its call makes the generator (`GEN`, whether it
awaits or not), and `await` of a script coroutine is `yield from` it. An `await` of a host
awaitable asks it `ready()` (a native through the glue); if it is not, the coroutine yields the
awaitable's word to whoever resumes it, and once resumed it reads the awaitable's `result()`
(raising its error, `await_failed`). An async method is the C++ path's: a method whose body calls
its generator function (`Class_method(self, ...)`), so only that function is a generator. A
coroutine given to the host (a parameter `Coroutine[T]` of a host function) is wrapped as the
runtime's `Coroutine<T>` (`vm_host.hpp`'s `VmCoroutine`): its `next()` resumes the VM generator
through `snakehead::vm::resume`, giving the host's scheduler the awaitable the coroutine waits
on, or the coroutine's result when it returns; an exception the host throws into it (a
cancellation) is raised at the coroutine's `await`. The wrapper traces the generator, so the
collector keeps it while the host holds the coroutine.

A host function or method taken as a value is a lambda calling it (the checker makes it, for
both paths: SPEC.md 5.2 B19), so the VM sees an ordinary closure. An `X | None` of an int, a
float, a bool or a str in a host's signature is the VM's Any word, which the glue converts to and
from generated code's `std::variant` (`union_from_word`, `snakehead::vm::box_value`), the form
`snakehead::host_optional` gives the host as its `std::optional`. A tuple of such values (a host
field `tuple[int, int]`, a `std::pair`) is converted item by item; one the host gives is made
with the image's type of the tuple, which the VM passes the native after its arguments. A host's
module variable (`counter: Annotated[Counter, cpp("shapes::counter")]`) is a native reading it
at each use. With `runner` in `[host]` the glue defines `snakehead_vm_runner`, and shvm's `main`
hands its body (loading and running the image) to the host's function, as the C++ path's
generated main hands it the program's entry. A host's field read through a script subclass
(`self.x` of a class deriving from `Point`) is the glue's read of the host object's field; the
VM's words of the object are the script's fields only.

**Containers and callbacks across the boundary** (`vm_host.hpp`'s crossing). Some of the VM's
containers have the layout the host's `snakehead::list<T>` and `snakehead::dict<K, V>` have:

- a list of ints, floats, bools or strs;
- a dict of str or int keys whose values are 8-byte words: ints, floats, and, on a 64-bit
  target, strs and such lists.

These cross as themselves, as on the C++ path (SPEC.md 5.2 B13 to B16): a change either side
makes is the other's, and the host may keep one in a `Handle`. One the host makes is given the
VM's type when it crosses back (`snakehead::vm::adopt_items`), and so is a list among its values.

The VM holds the other containers otherwise: a dict of other keys holds Anys, a set holds Anys,
and a list of a host's objects holds the objects' headers. These cross as a copy. The glue
writes the copy back into the script's container when the call returns, by clearing the
container and adding each item again. This differs from the C++ path in the following ways:

- A host that keeps such a copy past the call has its own copy.
- The same container passed twice is two copies, and the last write-back wins.
- A container inside a copy is copied in turn.
- A copy the host returns is a new object.
- A set written back may iterate in another order than CPython's, because its table was
  rebuilt.

A tuple inside a set or such a dict is a tuple of Anys, as dynamic code's are.

A `Callable` parameter is the VM's function value, wrapped in a `snakehead::fn` whose call runs
it (`snakehead::vm::call_value_word`). The host calls it under the same contract as a C++ path's
closure: inside a host entry of its own. An exception the function raises is left pending, and that
entry takes it at its end,
and a host function that calls it while the script waits is marked `@reenters`. A host must not
call it from an interrupt handler or from another task, because the VM's registers and frames
belong to the task that runs it.

A driver's entry module now declares the script's classes as the driver uses them:

- **Fields:** each field is a member (`vm_host.hpp`'s `Field`) that reads and writes the VM's
  object by name, so `item->name` and `m->x` work.
- **Host-based classes:** a class deriving from a host class has the descriptor the VM fills in
  when it loads the class (the glue's `<class>_descriptor`), so `snakehead::is<T>` and
  `snakehead::as<T>` know its objects.
- **Classes with a script `__init__`:** `snakehead::make<T>()` makes the VM's object, and
  `snakehead::init` runs the script's `__init__`, the C++ path's two phases.

`tests/hosts/poison` stays out of the VM's tests. Its driver keeps a raw pointer past a
collection, to see the freed cell poisoned. The VM's collector scans the C stack
conservatively, so that pointer keeps the object alive, and there is no freed cell to see.

`tests/vm_test.py` runs `tests/hosts/counter/tally.py`
(functions, a header), `tests/vm/hosts/gauge/meter.py` (classes of a header),
`tests/hosts/attrs/points.py` (classes of a C++ module), `tests/hosts/counter/report.py`,
`tests/vm/hosts/driven/` (a driver calling the script), `tests/hosts/tasks/` (coroutines run by a
host's scheduler, with host awaitables and exceptions), `tests/hosts/regions/` (generators the
driver resumes and drops, under the collector's steps), `tests/hosts/reflect_gc/` and
`tests/hosts/tracebacks/`, and `tests/hosts/entries/`, `tests/hosts/churn/` and
`tests/hosts/boundary/` (script subclasses of host classes, the host calling their overrides and
their exceptions crossing it), `tests/hosts/attrs/attrs.py` and `optionals.py` (a runner, a
module variable, `X | None` and tuples across the boundary, subclasses with host fields) and
`tests/vm/hosts/gauge/values.py` (host functions and methods as values), and
`tests/hosts/tree/forest.py` (callbacks, lists, a driver narrowing a host pointer to a script
class and reading its fields), `tests/hosts/tables/ledger.py` (dicts and sets both ways, kept by
the host) and `tests/hosts/reentry/reentry.py` (a driver making the script's objects in two
phases and reading their fields), as CPython runs them with their hosts' Python twins.

### 9.14 The object header and atomics on a 32-bit core

**The object header (open point 2).** `gc::Object` is a type pointer, 8-aligned on every target
(gc.hpp says why): 8 bytes on a 32-bit core, 4 of them spare. The compiler already puts a derived
type's first 4-byte field in them: under the Itanium C++ ABI, which arm-none-eabi-gcc follows, a
base with a constructor of its own leaves its tail padding to the derived class. A
`struct : Object { uint32_t n; }` is 8 bytes, and a VM function value (`FnObj`: function, self, a
count) is 16. Where the first field is 8 bytes, the spare 4 are lost. `ptype /o` in gdb over the
QEMU firmware's types found three to pack, each by 8 bytes, since an arena block is a multiple of
8:

| Type | Before | After | How |
|---|---|---|---|
| `StrObject` (every str) | 24 B | 16 B | its byte size (`size_t`) first, in the header's spare 4 bytes, then its length in code points (`int64_t`) |
| `VObj` (every object of a script class, an int beyond 48 bits, a type as a value) | 16 B + fields | 8 B + fields | the shape of a tuple's fields (`tref`) moved to `VTuple`, the only type that reads it |
| `EnumBox` (an enum member in an `Any`) | 24 B | 16 B | its position as 32 bits, not 64 |

On a 64-bit host nothing moves (the header has no spare bytes there). The others have no gain to
take: a generator (`GenObj`, 32 B) and an exception (`BaseException`, 40 B) each have two holes
of 3 bytes, but closing them leaves them 28 and 36 B, the same blocks of 8. A program that keeps
1,000 objects of a two-field class, 1,000 strs of four characters and 1,000 tuples
(`objs.py`, QEMU, `mcu` profile) needed an arena of 120 KiB (116 KiB fails). It now runs in 104
KiB (100 KiB fails): 16 bytes for each object and str, as the table says.

**Atomics on an ARMv6-M core (open point 3).** The Cortex-M0+ has no `ldrex`/`strex`, so GCC
compiles `std::atomic`'s read-modify-writes, and every 8-byte access, to calls of `__atomic_*`
functions. On the Pico, pico-sdk's `pico_atomic` gives them (with its hardware spinlock, for two
cores). For any other ARMv6-M board, `runtime/mcu/freertos/atomic_armv6m.c` gives them with the
core's interrupts masked (PRIMASK) around each: atomic on one core, which is where the program's
tasks run. `runtime/mcu/build.py --board qemu-mps2 --config 'profile.release.cpu="cortex-m0plus"'` builds the runtime, the
VM, FreeRTOS (its CM0 port) and newlib's ARMv6-M variant (`Tag_CPU_arch: v6S-M`, and no
ARMv7-M instruction in the binary) and runs it on QEMU's M3, which runs ARMv6-M code as it is.
Only `__atomic_fetch_and_4` is called (the interrupt flag's clear, `interrupt.hpp`); the jobs,
which use the others, are not built on a microcontroller. All 28 cases of `tests/vm/cases` give
the output shvm gives.

### 9.15 The VM on Windows

`runtime/vm/build.py` builds `shvm.exe` on Windows, with clang (the VM's dispatch is a computed
goto), and for Windows on another machine with `--target=x86_64-w64-windows-gnu` and MinGW's libraries.
Three things were Linux's alone:

- **The roots.** `scan_host_ranges` (`mini.cpp`) scans the executable's writable sections, found in
  its PE header, and the thread's stack up to its limit (`GetCurrentThreadStackLimits`).
- **The C heap.** It is a root on every desktop: a loaded image's constants, for one, are in a
  `std::vector`, and without it 16 of the 108 programs of tests/vm/cases went wrong with a
  collection every 997 allocations (1 without). On Linux the collector's allocator replaces `malloc`. On Windows a program can
  only replace `operator new` and `delete`: what the C++
  library holds is scanned, a block of `std::malloc` is not. The runtime keeps no reference in such a
  block alone. `-DSNAKEHEAD_GC_MINI_OPERATOR_NEW` builds that way on Linux, to test it. The allocator's region is
  128 GiB of reserved addresses (less where the system refuses), which take memory as they are used: a list's
  items are in it.
- **Weak symbols.** What an executable has beside the VM (a host's natives, a program's image, a runner,
  a board's measure of its stack) was found by weak symbols. It is now a table, `linked`
  (`vm_host.hpp`), of which `linked.cpp` fills in the parts that the build names with macros.

macOS has its parts in the same places (`getsegmentdata`, `pthread_get_stackaddr_np`, `mmap`): they are
written, and neither compiled nor tested.

## 10. Open points

1. Whether the C++ path's `Any` should be NaN-boxed as the VM's is (section 9.7), measured on the
   RP2040 (section 4.5). Needs the board: the question is the time of a dynamic operation on an
   M0+ executing from flash through the XIP cache, with its wait states, against the RAM an
   8-byte `Any` saves. QEMU executes the code but models neither the cache nor the timing.
2. Done (section 9.14): 8 bytes with 4 spare, which a derived type's 4-byte field already takes;
   strs, objects of script classes and enum boxes are 8 bytes smaller on a 32-bit core.
3. Done (section 9.14): `pico_atomic` on the Pico, `runtime/mcu/freertos/atomic_armv6m.c`
   (PRIMASK) on other ARMv6-M boards, run on QEMU with `cpu = "cortex-m0plus"`.
4. The Pico build is done (section 9.2) but not run on hardware: the next step is a Pico with
   the Debug Probe's UART, `snakehead repl --device "socat - /dev/ttyACM0,raw,echo=0"`. Needs the
   board. What QEMU can stand in for is done: the same code for ARMv6-M (section 9.14) and the
   program in flash read in place (open point 10). What only the board shows: pico-sdk's boot and
   clocks, its UART over USB, the RP2040's own memory map, and its timing.
5. The VM's coverage: every program of `tests/corpus_test.py` (section 9.5, "Every program of
   corpus_test"), reflection's steps 2 to 4 included. Left: a few element types and operators
   the compiler refuses by name for the VM; those tried (an Enum of int and str values, a
   tuple of mixed items indexed by a variable, a generic method overridden) the checker refuses
   on the C++ path too. The host boundary is done (section 9.13), with copies
   where the VM's containers have another layout. Register
   types in the image, verified at load (section 4.2): done for the variables' registers
   (section 9.2, "Registers"). The temporaries have no types recorded, by design:
   [moving_gc.md](moving_gc.md), section 4.5, has the reason.
6. Done. The corpus runs on the mini collector (section 9.9), and so do the runtime's own tests:
   `tests/runtime_test.py --gc-mini` builds tests/runtime with runtime/src/gc/mini.cpp in a 4 MiB
   arena. The 10 that applied then pass, also with a collection before every 7th allocation and every
   collection compacting (`SNAKEHEAD_GC_MINI_STRESS=7 SNAKEHEAD_GC_MINI_MOVE=1`). The other 10
   (13 of 40 now) are of the precise collector's contract and say so in their text (`runtime_test: not
   gc-mini`): worker threads and a heap a job (the mini collector has one heap and runs a job
   at its submit), `release()` giving a cell back, the incremental mark, an exact count of the
   live objects. The first run found one check too strict: `int_big.cpp` wanted a big int's
   address 16-aligned, where the word needs only its low two bits clear (the mini collector's
   cells are 8-aligned).
7. Done (section 9.9).
8. The VM's speed (section 9.6): measured on the RP2040 itself (open point 4). Storing the pc
   only before an instruction that can raise, and keeping the VM's registers in machine
   registers, were measured or weighed and are not done (section 9.6, "The two ideas left").
9. Done (section 9.3, "Lists of the fixed-width types"). Dicts keep a fixed-width value as an
   int or a float: an entry is a key, a value and a hash, and a narrower value would save at
   most 7 of its 24 bytes or more, for another set of instances of the dict operations.
10. Done. Images run in place from flash (section 3.3). A firmware that runs a program linked into
    flash is built (`runtime/mcu/build.py --vm PROGRAM`, runtime/mcu/vm_main.cpp, section 6):
    the image is a constant of the firmware, read in place by the `mcu` profile and copied into
    RAM by `mcu-fast`. The loader now reads in place what it used to copy into RAM: each
    function's tables (its lines, handlers and register types: records the image lays out as the
    loader reads them, on a 4-byte boundary), its names and file, its class's field names, and
    the source lines a traceback shows (found in the image when one is shown, through
    `snakehead::add_source_lookup`, not kept in a map). Image version 20 writes a NUL after
    each of those names, so they serve as C strings where they are. On QEMU (`mcu` profile), the
    C heap the loader uses for `tests/cases/hunted.py` (a 20 KB image) went from 35,832 B to
    15,424 B, and `super_init_skipped_word_edges.py` (a 59 KB image, classes of up to 129
    fields), which ran out of heap while loading, now loads in 39,004 B and runs as CPython
    does. Each function's parameters for dynamic code's calls are read in place too: their
    types are words of the image (read with `memcpy`, as they sit on no 4-byte boundary), and a
    parameter keeps its name and its default where the image has them, in a record of 16 bytes
    on a 32-bit target where it took 72 (two `std::string`s, an `int64_t` and a
    `double`). On QEMU the loader's C heap went from 15,580 B to 12,464 B for
    `tests/vm/cases/dynamic_calls.py`, from 15,424 B to 13,900 B for `hunted.py` and from 39,004 B
    to 37,804 B for `super_init_skipped_word_edges.py`. What the loader makes in RAM is now what
    the VM writes or what the image cannot hold in the target's own layout: the constants (a
    str is an object of the collector, with a header the collector writes), the types and the
    class records (a class's collector type, its descriptor and per-field facts, which the
    runtime links by address), each function's record, and the links between them. Laying those
    out in the image as the target's structures would tie the image to one build of the runtime
    (pointer size, header layout, descriptor fields), where one image now runs on every target
    (section 6).
11. Done: the arena compacts ([moving_gc.md](moving_gc.md), stages 2 to 4). The question was the
    fragmentation of the mini collector's arena by growing list buffers (`churn.py`, section 9.1):
    a separate region for buffers, or compacting them (they have one owner, the list).
    `vm_dynamic_sets` shows it too: at 256 KiB its set tables do not fit (section 9.9).
    Two changes of the allocation policy alone were tried on `churn.py` (QEMU, 32-bit) and
    dropped. Before: 172 KiB fails (live 111,216 B, free 52,624 B, largest free block 1,152 B,
    for a 1,514 B string), 176 KiB runs. (a) Free lists in address order, small blocks from the
    lowest block that fits and large ones from the highest: 172 KiB runs, 160 KiB fails. (b)
    Pages of 512 B, each of one cell size, for blocks of 128 B or less: 168 KiB runs but 172 KiB
    fails. Pages that are 30–40% live then hold the free space, in cells of their own size. The
    threshold moves by a few KiB with when the collections fall, which is as much as either
    change gained. About 70% of the arena is live when churn fails, and at that share a
    collector that never moves an object keeps leaving holes too small for a 1.5 KiB string.
    What would help is moving the objects that only precise traces reach (mostly-copying: an
    object a conservative root points at stays where it is). The design and its measurements
    are in [moving_gc.md](moving_gc.md): roots pin 2–3 KB, and a sliding compaction would leave
    a 17–28 KB free block where churn fails today. Done on the C++ path (moving_gc.md, stages 2
    and 3): the mini collector compacts when an allocation would fail for want of a large enough
    block, and churn now runs in 124 KiB on QEMU. On the VM, script-class objects are traced by
    their fields' types and its containers by their recorded kinds (stage 4), and churn runs in
    176 KiB instead of 224 KiB.
12. Build options for where the image lives and how fast it runs: built (section 6,
    runtime/vm/profiles.py, docs/build.md), with the profiles `desktop`, `mcu` and `mcu-fast`.
    Left: measuring each on the board (open point 4), the hot paths in SRAM above all, and
    direct threading. Needs the board: what the profiles trade is execution from flash through
    the XIP cache against copies in SRAM, which QEMU executes alike, at no cost of its own for
    either. Direct threading (each instruction's handler address in the code, in place
    of its opcode) was not built: an instruction is one 32-bit word with its operands, so the
    address would need a word of its own, twice the code in RAM, for a dispatch that computed
    goto already does with one load from a table in flash.
13. Done (section 9.8, "Calls in the loop"): dynamic code's calls with keywords are pushed in
    the dispatch loop as positional ones are, and what still enters the loop again from C++
    checks the C stack left and raises `RecursionError` before it overflows.
