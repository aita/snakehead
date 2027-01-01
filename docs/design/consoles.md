# Game consoles without an operating system

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: experiment** (checked 2026-12-25). A mark in steps is a trial, off by default
([mini-steps.md](mini-steps.md)). Not built: a text builder
with a growing buffer (section 8).

Snakehead programs on a Game Boy Advance and on a PlayStation: the runtime and the mini collector
of [microcontroller.md](microcontroller.md) without FreeRTOS. Both run compiled programs and the
register VM, with CPython's output, and a game or a demo with pictures and buttons. Neither is a
supported target; section 9 says what that would take.

Every number here is an emulator's. The GBA's are mGBA 0.10's, whose cycle counts are close to
the console's. The PlayStation's are those of the 2015 Beetle PSX core, which models the
instruction cache and the memory's wait states less exactly: read them as an order of magnitude.
Nothing has run on a console.

## 1. The machines

| | Game Boy Advance | PlayStation |
|---|---|---|
| CPU | ARM7TDMI (ARMv4T), 16.78 MHz | R3000A (MIPS I), 33.87 MHz, 4 KiB of instruction cache |
| Lacks | floats, a divide instruction, atomic instructions | floats, atomic instructions |
| RAM | 32 KiB fast (32 bits wide), 256 KiB slow (16 bits, 2 wait states) | 2 MiB |
| Program | in the cartridge, read in place (16 bits, 1 to 3 wait states) | in RAM |
| Toolchain | Ubuntu's `gcc-arm-none-eabi`, newlib | GCC for `mipsel-none-elf`, built by boards/ps1/toolchain.sh |
| Emulator | libmgba, headless | a libretro core under OpenBIOS, headless |

## 2. What is built

In `runtime/mcu/`:

- **`bare/`**: what `freertos/` gives, for one thread and no scheduler: the collector's port (root
  ranges, clock), newlib's system calls, the atomic operations as plain ones (`atomic.c`), and the
  few functions of libstdc++ in use (`libstdcxx.cpp`, section 8) and of `<stdio.h>` (`stdio.c`). The
  build defines `thread_local` as nothing: there is one thread.
- **`boards/gba`, `boards/ps1`**: startup, linker script, interrupts (the vertical blank, a
  timer), a 64-bit cycle count, output, and a runner for this machine that gives the program's
  output and exit status, holds buttons and takes pictures. The READMEs there say how to build
  and run.
- **`host/`**: host APIs for typed Python. `console` (frame, buttons, cycles, collect), `gba`
  (bitmap modes, sprites), `psx` (two pages, flat and shaded triangles). Each has a CPython twin.
- **`games/`, `bench/`**: the programs measured below.
- **`check.py`**: programs on a board against CPython. **`cycles.py`**: the cycles by function on
  the GBA. **`sizes.py`**: a firmware's bytes by part.

**Memory on the GBA.** The fast RAM holds the runtime's data (5 KiB), the stack (12 KiB) and 14
KiB of code: the collector in ARM code, `memcpy` and `memset`, and the compiler's helpers for
64-bit multiplication, 32-bit division, floats and bit scans. The slow RAM holds the arena (208
KiB, `--arena`) and the C heap. The VM's tables and registers are in the slow RAM too, with an
arena of 160 KiB, since its loader takes some 35 KiB of C heap. What the C heap has not taken is not idle: when a collection
leaves less than a quarter of the arena free, all but 12 KiB of it becomes a second arena (`more_arena` in `bare/snakehead_bare.cpp`; not with
`--arena`, which says the size). `bench/frames.py` with 5,600 objects then has 230 KB instead of 198 and 3 collections instead of 8, its mean frame 1.8 ms instead of 3.2; on
the VM, 212 KB instead of 152, 4,600 objects fit where 4,000 ended for want of memory. Its dispatch loop stays in the
cartridge (`--hot-sram off`): it is larger than the fast RAM left.

**What the emulators need.** No console's ROM is used. mGBA has a replacement of its own. OpenBIOS
is built outside the repository with one change (boards/ps1/README.md). The GBA header's logo and
the PlayStation header's region text are blank, so a console would refuse both files as they are.

## 3. Compatibility

`check.py` against CPython 3.14; the sample is every fifth program of `tests/cases` that has an
entry point.

| | GBA | PlayStation |
|---|---|---|
| `tests/cases`, the sample, C++ | 55 of 58 | 55 of 58 |
| `tests/vm/cases`, C++ | 73 of 87 | 78 of 87 |
| `tests/vm/cases`, the VM | 80 of 87 | 82 of 87 |

What differs:

- **Memory:** programs that keep hundreds of thousands of objects or fill the arena on purpose.
- **The GBA's 12 KiB of stack:** recursion ends in a `RecursionError` early (a test that expects a
  depth differs). A function whose own frame is larger than that crashes; a large display of literals no longer
  makes one ([displays.md](displays.md)).
- **The machine:** no jobs; stdout and stderr are one device, so an error's report stands among the
  output; a traceback has no source text; mGBA's log ends a message at a NUL character.
- **newlib's `pow` and `exp`**: a result may differ from CPython's in the last digit.
- **The VM's own cases:** four of `tests/vm/cases` do not run on the C++ path on any machine
  (`attribute_reader`, `class_attributes_by_name`, `typed_reads_dynamic`, `yield_into_globals`).

## 4. Size and speed

| | GBA | `opt-level = "s"` | and `int = 32` | PlayStation | `opt-level = "s"` |
|---|---|---|---|---|---|
| `print("hi")`, code and constants, KB | 43 | 43 | 42 | 66 | 66 |
| a game's loop: sprites, lists, ints, no `print` | 67 | 65 | 54 | | |
| the measurements' program (`bench/ops.py`) | 82 | 78 | 59 | 135 | 127 |
| the same on the VM: firmware for this image | 226 | | | 362 | |
| the same on the whole VM (`--whole-vm`) | 716 | | | | |
| data and bss beside the arena | 1.8 | 1.8 | 1.8 | 7, 4 of them the output's ring | 7 |
| stack used by `bench/ops.py` | 1.9 | 1.8 | 1.3 | | 1.3 |
| C heap used by `bench/ops.py` | 0.3 | 0.3 | 0.3 | | 0.3 |

The runtime is compiled for size (`-Os`) and the program for speed (`-O2`); `opt-level = "s"`, or
`opt-level = "s"` in `[profile.release]` of the project file, compiles the program for size as well. On the GBA that saves 2 to 4 KB,
and the shooter works 10% of a frame instead of 9.

`runtime/mcu/sizes.py` says where it goes, from the linker map of a build with `--no-lto`: link-time
optimisation leaves no map by file.

**What keeps it small,** with nothing to ask for (the sizes are the GBA's):

- **Link-time optimisation,** 10 to 20 KB, but for the collector, which `link.ld` places by its object's
  name, and the VM.
- **The text of an exception's arguments, 20 KB.** A report prints any value, so it linked the `repr()` of
  each kind: floats, big integers, bytes, the Unicode tables. Now a str, no argument and a missing
  key are known to the report; what makes an exception with another argument links the rest
  (`link_argument_texts`, any.hpp). The report itself reads the traceback where it is.
- **Exception classes by name, 13 KB.** An argument too big for a host function named its class by a
  string, and the table of the names linked all sixty.
- **`<stdio.h>`'s output half, 7 KB** and 1 KB of C heap: `bare/stdio.c`, without a buffer, so a program
  that ends in a fatal error loses no output. A format of a float is written as it stands.
- **One function makes every exception class without fields,** 2.4 KB.
- **A firmware for one program's image** has the instructions and natives that image uses
  (`snakehead build --vm -X uses` lists them) and refuses another's: 226 KB where the whole VM is 716.
- **RAM:** two arenas are described and not sixteen (2 KB), and the first runtime error takes no 16 KB of
  C heap for a walk of the stack that a board cannot do. `-fconserve-stack` keeps a frame from taking in the
  buffers of what is inlined into it: a method's recursion went 28 levels deep without it, 164 with it.

**What was left out.** Before, the same program took 266 KB:

- **`std::to_chars` of floats, 124 KB:** libstdc++'s tables, which the shortest form of a float
  needs as well as a precision. Every build now takes the digits from the runtime's core
  (`runtime/src/core_number.cpp`, [c-core.md](c-core.md)): 64-bit integers and 0.8 KB of tables, no
  allocation. (Before that a microcontroller's build had exact arithmetic of its own on integers of up to
  1,280 bits, with no table: a program that prints ints and floats was 2.5 KB smaller with it. The core's
  digits have not been timed on a board.)
- **newlib's `printf` of floats, 10 KB:** nothing in the runtime uses it.
- **The Unicode tables, 33 KB:** every program took them for two questions, whether `repr()` escapes a
  character and what digit `int()` reads. Both have tables of their own now, 2 KB
  (`runtime/src/core_unicode.cpp`); the large ones are linked where a program calls a method that needs
  them, such as `upper()` or `isalpha()`. The whole VM, whose programs may call any, keeps them.
- **The source map's reader, 15 KB,** and libstdc++, 4 KB: section 8.
- **The unwinder, 5 KB:** newlib's `setjmp` names one of its routines, and nothing calls it
  (`bare/syscalls.c`).
- **Big integers** (`int = 32` or `64`), 18 KB of `bench/ops.py` and 32 KB on the
  PlayStation. Section 6 has what that does for speed.

The speeds are of builds without link-time optimisation, which puts the called function of a row into its
loop; the rows that it leaves alone are as fast with it. Microseconds an operation, a loop's own cost (the first row, which also makes an int of the
counter) taken off; the smallest are within what that hides:

| | GBA, C++ | GBA, VM | PlayStation, C++ | PlayStation, VM |
|---|---|---|---|---|
| an iteration with an int `^` | 9.7 | 34.2 | 2.3 | 10.9 |
| `list[int]` write | 2.1 | 33.3 | 0.7 | 12.5 |
| two list reads and an int `*` | 12.4 | 110 | 1.0 | 33.4 |
| list read and `// 7` | 69.4 | 142 | 6.6 | 30.9 |
| function call with an int `+` | 8.4 | 95.0 | 3.2 | 31.0 |
| method call, `self.x += n` | 10.2 | 120 | 3.4 | 42.6 |
| object of two fields made | 25.0 | 186 | 14.1 | 83.2 |
| `dict[int, int]` read | 35.7 | 74.3 | 11.1 | 25.5 |
| `dict[str, int]` read | 142 | 202 | 33.0 | 57.3 |
| float `+` | 7.9 | 21.6 | 4.1 | 9.8 |
| float `*` | 8.7 | 21.8 | 7.6 | 17.4 |
| float `/` | 37.2 | 67.0 | 14.8 | 22.6 |
| `str(int)` | 370 | 454 | 97.7 | 143 |
| f-string of two ints | 559 | 854 | 147 | 309 |

- **Floats cost less than feared:** in software, an addition or a multiplication is 130 to 150
  cycles on the GBA with the helpers in the fast RAM. From the cartridge they took 19 and 15 µs,
  and a division 136.
- **64-bit ints are felt in division,** some 1,100 cycles on the GBA, and in `str()`
  of one past 32 bits, which divides for each two digits. Additions and comparisons are pairs of
  instructions.
- **The bus is most of the GBA's cost.** An instruction from the cartridge waits; what is worth
  the fast RAM has to be chosen, and 14 KiB is about what is left of it.
- **On the GBA the VM is 2 to 17 times slower than C++** on calls, objects, lists and ints, and 1.1 to 2.9
  times on dicts, strings and floats, where most of the time is the runtime's in both.

## 5. Does a collection fit in a frame?

A frame is 16.7 ms. A whole collection with a chain of small objects kept (`bench/pauses.py`), in
milliseconds:

| live objects | GBA, 208 KiB arena | GBA, 64 KiB | PlayStation, 1 MiB | PlayStation, 128 KiB |
|---|---|---|---|---|
| none | 3.0 | 1.6 | 5.3 | 1.9 |
| 100 | 4.7 | 3.3 | 6.3 | 2.8 |
| 500 | 11.3 | 10.0 | 9.7 | 6.2 |
| 1000 | 19.5 | 18.1 | 13.9 | 10.4 |
| 4000 | 68.7 | does not fit | 39.0 | 35.7 |

**When some hundreds are live:** 800 small objects on the GBA and 1,300 on the PlayStation fill a
whole frame, with nothing left for the program. An object is 16 µs on the GBA, 275 cycles, and 8 on
the PlayStation.

The garbage does not count: the sweep reads the marks a word of the bitmap at a time, 256 bytes of the
arena, and makes what lies between two live objects one free block. (It visited each dead block before:
19.7 of the shooter's 25.6 ms.) What is left without a live object is the arena's
size, for the bitmaps, and the roots: 5 KB of data and stack are 1.3 ms on the GBA. The GBA game (`games/gba/shooter.py`: 24 invaders, an object for each shot and spark,
1,800 frames) and the PlayStation's demo (`games/ps1/spinner.py`: 28 shaded triangles a frame, 48
new points a frame and more, 900 frames), with the program at `-O2`:

| | arena | work, of a frame | collections | longest | frames late |
|---|---|---|---|---|---|
| shooter | 208 KiB | 9% | 2 | 4.4 ms | 0 |
| shooter | 64 KiB | 9% | 7 | 3.0 ms | 0 |
| shooter | 32 KiB | 9% | 14 | 2.7 ms | 0 |
| spinner | 1 MiB | 43% | 6 | 6.5 ms | 0 |
| spinner | 256 KiB | 43% | 26 | 3.5 ms | 0 |
| spinner | 64 KiB | 44% | 106 | 2.8 ms | 0 |

So both run at 60 frames a second and drop none. A program that keeps a thousand objects, or fills
most of a frame, still drops one at a collection; one
that knows its quiet moments can choose them (`console.collect()`).

**Roots.** At a safe point of compiled code every reference is in the shadow stack, so a collection asked for there scans
no RAM ([microcontroller.md](microcontroller.md), "Marking"). What the scan of the stack, data and bss kept beside the live objects, on the GBA:

| | live bytes, precisely | more by the scan, on average (at most) | |
|---|---|---|---|
| the shooter, 100,000 frames, 16 KiB arena, 1,475 collections | 1,198 | 57 (608) | no growth |
| trees made and dropped, with 8 module variables and 2 locals that hold ints in the arena's range of addresses | 3,404 | 97 (792) | no growth |
| a linked queue, one in and one out, with two such ints in module variables or in locals | 656 | everything | out of memory |
| three scenes in turn, a collection as each is left | 5,528 | 17,200 | the scene just left |

The third is the known weak case of a scan: a word that points at one node keeps every node after it. With precise roots
none of the four keeps a byte more, the collections of the first three are 1.5, 2.3 and 1.1 ms shorter, and the
scenes' 3.2 ms instead of 20.5. (They are collected by `gc.collect()`, which the compiler knows; `console.collect()` is a call into C++, no
safe point, so it still scans.) The roots are the frames that compiled code links for them anyway: without those a program's code is 0.5 to 2 KB
smaller and the shooter's work 8% of a frame instead of 9%, which is what precise roots cost.

## 6. An int of 32 bits

`int = 32` (here also `int = "native"`; [int-size.md](int-size.md)) makes `int` 32 bits that wrap. The
measurements' program with each size, in microseconds as in section 4:

| | GBA: `big` | `64` | `32` | PlayStation: `big` | `64` | `32` |
|---|---|---|---|---|---|---|
| code and constants (`opt-level = "s"`), KB | 78 | 60 | 59 | 127 | 98 | 95 |
| an iteration with an int `^` | 9.7 | 4.7 | 4.0 | 2.3 | 0.9 | 0.8 |
| two list reads and an int `*` | 12.4 | 11.3 | 4.1 | 1.0 | 2.8 | 1.6 |
| list read and `// 7` | 69.4 | 63.1 | 21.7 | 6.6 | 11.8 | 2.4 |
| function call with an int `+` | 8.4 | 9.1 | 7.1 | 3.2 | 5.5 | 3.2 |
| method call, `self.x += n` | 10.2 | 10.1 | 7.3 | 3.4 | 7.3 | 3.5 |
| object of two fields made | 25.0 | 26.7 | 23.8 | 14.1 | 12.0 | 9.0 |
| `list.append` | 9.6 | 9.1 | 6.6 | 6.5 | 7.3 | 3.9 |
| `dict[int, int]` read | 35.7 | 30.9 | 31.6 | 11.1 | 13.0 | 7.4 |
| `dict[str, int]` read | 142 | 101 | 101 | 33.0 | 23.5 | 22.2 |

**In a game,** `shooter.py` with an arena of 64 KiB works 7% of a frame
instead of 11, and its code is 58 KB instead of 79 (`opt-level = "s"`). The loop's own cost is taken off every row but its
own, so what the loop gains comes on top; the PlayStation's rows of a few microseconds also move with where the code falls in its 4 KiB cache.

**What it costs** is what wraps: a 16.16 product, a linear congruential random number. Those are
written in `i64` or `u32`, which keep their width.

**Why not a tagged word of 32 bits,** which would keep Python's int? The word of an int of any size has
64 bits on every target. Cycles an operation on arrays of 64 (a copy taken off),
against a machine integer and against a hand-written 32-bit word: a small integer of 31 bits
with a tag, whose overflow leaves for a slow path:

| | bytes | GBA: `+` | `*` | `//` | `<` | PlayStation: `+` | `*` | `//` | `<` |
|---|---|---|---|---|---|---|---|---|---|
| `Int`, big integers | 8 | 76 | 206 | 965 | 52 | 26 | 37 | 221 | 28 |
| 64 bits that wrap | 8 | 16 | 129 | 872 | 24 | 19 | 37 | 353 | 25 |
| 31 bits and a tag | 4 | 36 | 159 | 395 | 42 | 21 | 28 | 66 | 18 |
| `i32` | 4 | 4 | 4 | 350 | 8 | 10 | 16 | 52 | 13 |

A `list[int]` takes 8 bytes an element; with a 32-bit word, 4.

**What a tagged 32-bit word would touch:** the word itself and every fast path on it
(`bigint.hpp`, `int.hpp`); the compiler's proven ranges, computed as `int64_t`, which would convert at
each boundary; the VM's registers, 64-bit slots shared with floats; the collector's tagged edges,
which tell an address from a small integer; host functions, which take `std::int64_t`.

**How often a game leaves 31 bits:** at once, where it multiplies. A product of two 16.16 numbers, a
linear congruential random number (`shooter.py`'s stars) and the sines of `spinner.py` (28 bits of
fraction) all pass 2**30, and each would then be a heap object.

**A tagged word does not pay.** It halves `+` and saves RAM in lists, but multiplication hardly gains, and a
program that multiplies would allocate where it does not today. `i32` in a hot loop, or
`int = 32` for the whole program, is 19 times faster than `Int` at `+` on the GBA and 50 times at `*`.

## 7. What the runtime needs

**A mark in steps,** if a program keeps thousands of objects: `--gc-steps`, a trial ([mini-steps.md](mini-steps.md)), compiled
and on the VM. What an object takes is its trace function (in the cartridge), its bits in the
bitmaps (in the slow RAM) and the call between the two.

Python's exceptions are no difficulty: a failing operation returns and its caller tests, with no unwinder
and no `longjmp`.

What came out of this in the shared runtime:

- A `list[i32]` had no text of its items where `int32_t` is a `long`, which is every 32-bit newlib
  target (`str.hpp`), and `int = "native"` did not compile there (`int.hpp`).
- With `SNAKEHEAD_MCU` the mini collector keeps the count that a safe point tests. Before, each
  iteration of a loop called the collector to learn that nothing was due: 21.8 µs an iteration on the
  GBA against 10.1. When it collects is unchanged.
- **Marking a reference** that points at a block's start in the only arena is one inlined test
  instead of four calls: an object takes 31 µs instead of 40 on the GBA, 19 instead of 23 on the
  PlayStation.
- **A stale word into a large free block** made the search for the block's start walk its bitmap, for each
  such word again. The mark remembers the longest walk: in one program with nothing live and an
  arena of 1 MiB, 8.0 ms instead of 24.3.
- **The recursion guard** gets the real stack from the boards (`set_stack()`), so that recursion
  ends in a `RecursionError` before the stack does, through the key function of `sorted()` too. On
  ARM and MIPS boards it reads the stack pointer: `__builtin_frame_address` made each function keep
  a frame pointer, which doubled the time of the plain loop in Thumb code. The test is four
  instructions a call and the registers they need; with the guard as it is now a call takes 9.4 µs
  on the GBA, where it took 7.4 with the depth alone.

## 8. Without libstdc++

**The boards link without it.** `bare/libstdcxx.cpp` gives the functions of the library's compiled part that
the runtime, the programs and the VM call: `operator new` and `delete`, what the headers call where
they would throw, the tree of `std::map`, the bucket counts of `std::unordered_map`, two clocks and
`std::string`'s members. The headers are still the library's. `build.py --libstdcxx` links the library
instead. What this gives:

- **Running out of C heap says so:** `Fatal error: memory exhaustion`, `the C heap is exhausted`, and
  exit status 1. The library, as newlib's toolchain has it, aborts without a word.
- **A new dependency shows.** The link has no C++ library to look in, so a function that the file lacks is
  an undefined reference; `tests/mcu_build_test.py` builds both boards this way.
- **Size,** the least of the reasons: 4 KB of `print("hi")` on the GBA, 34 KB on the PlayStation when it was done.

`tests/runtime/libstdcxx_small.cpp` tests the tree, the tables and the strings on the host. It is for one thread:
FreeRTOS's builds have more, need the library's guards for statics and `thread_local`, and keep it.

**What does cost are the library's headers.** Their templates were 12 KB of `print("hi")` when it was 78,
compiled into the runtime's own objects:

| | KB | where | what would replace it |
|---|---|---|---|
| `std::vector` | 2.6 | 18 files, 124 uses | arrays that grow, of the core; one body for each element size |
| `std::string`, `std::to_string` | 4 | 28 files, 731 uses | a text builder on the C heap, one type, no template |
| `std::unordered_set` | 0.5 | `report.cpp` alone, no longer linked by most programs | a list searched from its end |
| the rest (`std::pair`, iterators, algorithms) | 5 | | mostly goes with the first two |

Type traits, `std::variant`, `std::tuple`, `std::atomic`, `<bit>` and `<concepts>` are headers alone and
may stay: generated code names little else (`std::tuple`, `std::variant`, `std::pair` and the integer types).

**The source map is left out** with `SNAKEHEAD_MCU`. `report.cpp` finds a frame's Python line for a return
address through debug information and the source map beside an executable; a board has neither. Its
tracebacks have the entries whose place the compiler wrote, as before, and a return address is
printed as it is. That took 15 KB (30 on the PlayStation) off every program, with `std::stable_sort` and most of `std::map`. The VM has its
lines from the image.

**How this meets the core in mini-C++** ([mini-cpp.md](mini-cpp.md)). It should not become a second runtime:

- The core is linked without a C++ library by its own rules (mini-cpp.md, section 7), so what moves
  into it needs nothing of this section. Strings, lists, dicts and the collector are the first to go.
- What stays in the C++ layer is templates over `gc::Ref<T>`, which use the headers that are free.
- What is left is `errors.cpp`, `report.cpp` and the formatting of `str.cpp`, which build text with `std::string`.
  They need one text builder: written once in the core's profile, used by hosted builds too (below).
- Generated code does not change.

**What the text builder needs.** It comes with the core, not with the boards. The core has one
for messages in a buffer of a fixed size (`snakehead/core/message.hpp`); the one that grows is not built:

- One type that owns a growing buffer of bytes on the C heap, with room for a short text inside it, so
  that most messages allocate nothing. It moves and is not copied.
- Append of a view, a character, a repeated character (padding), an integer in a base, and a float's
  text; insert at the front for signs and prefixes; its length, its bytes, cut to a length.
- An end as a `str` of the arena without a second copy, which `std::string` cannot give.
- **No memory left** is a fatal error in one place, and the report of a fatal error itself must work in a fixed
  buffer.
- No template and no exception, so one body serves every caller.

## 9. Worth supporting?

**The GBA: not as a target to promise, but worth keeping as a board.** It needs only packages of
the distribution, runs headless, and counts cycles, which QEMU does not: it shows what a change of the
collector or the runtime costs on a small core. With a
mark in steps ([mini-steps.md](mini-steps.md)) its longest frame was 6 to 8 ms instead of 19 to 185. For games compiled code is what fits: at a tenth of its speed (an estimate from the
table, no game was run on the VM) the shooter would fill its frame.

**The PlayStation: an experiment to leave as it is.** The machine suits the runtime better (2 MiB,
three to four times the speed), but its toolchain has to be built, its emulator needs a changed
OpenBIOS, and its timings are the least certain. It showed that the runtime builds and runs on a
second 32-bit architecture without a change of its own.
