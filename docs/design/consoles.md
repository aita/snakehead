# Game consoles without an operating system (experiment)

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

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
  ranges, clock), newlib's system calls, the atomic operations as plain ones (`atomic.c`). The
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
arena of 160 KiB, since its loader takes some 35 KiB of C heap. Its dispatch loop stays in the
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
  depth differs), and a test whose one function has a frame of 20 KB crashes.
- **The machine:** no jobs; stdout and stderr are one device, so an error's report stands among the
  output; a traceback has no line numbers; mGBA's log ends a message at a NUL character.
- **newlib's `pow` and `exp`**: a result may differ from CPython's in the last digit.
- **The VM's own cases:** four of `tests/vm/cases` do not run on the C++ path on any machine
  (`attribute_reader`, `class_attributes_by_name`, `typed_reads_dynamic`, `yield_into_globals`).

## 4. Size and speed

| | GBA | PlayStation |
|---|---|---|
| `print("hi")`, code and constants | 96 KB | 182 KB |
| the measurements' program (`bench/ops.py`) | 123 KB | 233 KB |
| the same on the VM: firmware with its image | 676 KB | 1,127 KB |
| data and bss beside the arena | 5 KB | 11 KB, 4 of them the output's ring |
| stack used by `bench/ops.py` | 1.9 KB | 1.5 KB |

**Where it goes** (`runtime/mcu/sizes.py`, from the linker map of the GBA's `print("hi")`, in KB):
exceptions' reports and tracebacks 26, errors and exception objects 17, the collector 12, strings
and formatting 10, big integers 8, newlib 8, software arithmetic 4, the rest 18 (sections as the map
lists them, before equal strings are merged). The VM adds 318 KB of its own.

**What was left out.** Before, the same program took 266 KB:

- **`std::to_chars` of floats, 124 KB:** libstdc++'s tables, which the shortest form of a float
  needs as well as a precision. A microcontroller's build takes the digits from
  `runtime/src/float_text.hpp`: exact arithmetic on integers of up to 1,280 bits, some 2 KB of code,
  with no table and no allocation. Its text is `std::to_chars`'s, byte for byte:
  `tests/runtime/float_text.cpp` compares them, and 135 million texts of random floats had no
  difference. It is faster on most everyday values (`str(0.1)` 0.8 ms on the GBA against 5.2, `str(1
  / 3)` 3.2 against 1.9, `f"{x:.2f}"` 0.7 for both) and slower on extreme ones (`str()` of the
  largest float 24 ms against 2.4, its `.2f` 235 against 16).
- **newlib's `printf` of floats, 10 KB:** nothing in the runtime uses it.
- **The Unicode tables, 33 KB:** every program took them for two questions, whether `repr()` escapes a
  character and what digit `int()` reads. Both have tables of their own now, 2 KB
  (`runtime/src/unicode_data.cpp`); the large ones are linked where a program calls a method that needs
  them, such as `upper()` or `isalpha()`. The VM, whose programs may call any, keeps them.
- **The unwinder, 5 KB:** newlib's `setjmp` names one of its routines, and nothing calls it
  (`bare/syscalls.c`).
- **Big integers** (`--no-bigint`), 2 KB of `print("hi")` and 21 KB of a test of classes, lists and dicts.

A build without big integers is worth it for speed more than for size: a loop's
iteration takes 5.0 µs instead of 10.1 and a `dict[str, int]` read 100 instead of 141, while list,
attribute and float operations hardly change. On the PlayStation it saves 3 KB and 37 KB.

Microseconds an operation, a loop's own cost (the first row, which also makes an int of the
counter) taken off; the smallest are within what that hides:

| | GBA, C++ | GBA, VM | PlayStation, C++ | PlayStation, VM |
|---|---|---|---|---|
| an iteration with an int `^` | 10.1 | 35.4 | 2.3 | 11.5 |
| `list[int]` write | 2.1 | 34.8 | 1.2 | 15.6 |
| two list reads and an int `*` | 12.4 | 114 | 1.4 | 36.7 |
| list read and `// 7` | 69.4 | 144 | 8.5 | 40.3 |
| function call with an int `+` | 9.4 | 97.0 | 2.7 | 30.7 |
| method call, `self.x += n` | 10.0 | 123 | 3.5 | 44.0 |
| object of two fields made | 24.8 | 189 | 9.5 | 84.9 |
| `dict[int, int]` read | 35.2 | 74.9 | 12.7 | 26.1 |
| `dict[str, int]` read | 141 | 203 | 34.4 | 59.5 |
| float `+` | 7.9 | 22.5 | 3.7 | 12.6 |
| float `*` | 8.7 | 22.7 | 7.6 | 16.3 |
| float `/` | 37.2 | 67.7 | 17.3 | 23.2 |
| `str(int)` | 576 | 662 | 151 | 176 |
| f-string of two ints | 610 | 900 | 185 | 319 |

- **Floats cost less than feared:** in software, an addition or a multiplication is 130 to 150
  cycles on the GBA with the helpers in the fast RAM. From the cartridge they took 19 and 15 µs,
  and a division 136.
- **64-bit ints are felt in division,** some 1,100 cycles on the GBA, and in `str()`, which
  divides for each digit. Additions and comparisons are pairs of instructions.
- **The bus is most of the GBA's cost.** An instruction from the cartridge waits; what is worth
  the fast RAM has to be chosen, and 14 KiB is about what is left of it.
- **On the GBA the VM is 2 to 17 times slower than C++** on calls, objects, lists and ints, and 1.1 to 2.9
  times on dicts, strings and floats, where most of the time is the runtime's in both.

## 5. Does a collection fit in a frame?

A frame is 16.7 ms. A whole collection with a chain of small objects kept (`bench/pauses.py`), in
milliseconds:

| live objects | GBA, 208 KiB arena | GBA, 64 KiB | PlayStation, 1 MiB | PlayStation, 128 KiB |
|---|---|---|---|---|
| none | 5.1 | 4.1 | 8.0 | 5.3 |
| 100 | 9.2 | 8.2 | 10.4 | 7.7 |
| 500 | 21.6 | 20.6 | 18.1 | 15.4 |
| 1000 | 37.1 | 36.1 | 27.7 | 25.6 |
| 4000 | 129.8 | does not fit | 85.1 | 83.0 |

**Only when little is live:** some 400 small objects on the GBA and 550 on the PlayStation fill a
whole frame, with nothing left for the program. 31 µs an object on the GBA is 520 cycles, 19 µs on
the PlayStation 660.

In a game the garbage counts as well, and so the arena's size: a larger one collects less often
and longer. The GBA game (`games/gba/shooter.py`: 24 invaders, an object for each shot and spark,
1,800 frames) and the PlayStation's demo (`games/ps1/spinner.py`: 28 shaded triangles a frame, 48
new points a frame and more, 900 frames):

| | arena | work, of a frame | collections | longest | frames late |
|---|---|---|---|---|---|
| shooter | 208 KiB | 11% | 2 | 25.1 ms | 2 |
| shooter | 64 KiB | 11% | 7 | 11.3 ms | 0 |
| shooter | 32 KiB | 11% | 14 | 8.6 ms | 0 |
| spinner | 1 MiB | 57% | 8 | 59.6 ms | 8 |
| spinner | 256 KiB | 58% | 33 | 20.1 ms | 33 |
| spinner | 64 KiB | 63% | 137 | 10.2 ms | 137 |

So a small game with a small arena runs at 60 frames a second and drops none. A program that fills
half a frame and allocates in each one drops a frame at every collection, whatever the arena. One
that knows its quiet moments can choose them (`console.collect()`).

## 6. An int of 32 bits

An `Int` is a 64-bit word on every target. Cycles an operation on arrays of 64 (a copy taken off),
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

**It does not pay.** It halves `+` and saves RAM in lists, but multiplication hardly gains, and a
program that multiplies would allocate where it does not today. `i32` in a hot loop is 19 times
faster than `Int` at `+` on the GBA and 50 times at `*`, today.

## 7. What the runtime needs

1. **A mark in steps,** if a collection has to fit beside a program that fills half a frame. It
   would need a write barrier, which the mini collector does not have. The mark's cost has no one
   cause left: its loop is in the GBA's fast RAM, and what an object takes is spread over its trace
   function (in the cartridge), the bitmaps' words (in the slow RAM) and the sweep. A game's pause
   is longer than its few live objects explain: probably the sweep of the dead ones.
2. **Out of C heap** ends without a word: exit status 1 on the GBA, a breakpoint fault on the
   PlayStation (section 8). It should be the fatal error the arena gives.

Python's exceptions are no difficulty: they are jumps of the runtime's own, and work on both.

What came out of this in the shared runtime:

- A `list[i32]` had no text of its items where `int32_t` is a `long`, which is every 32-bit newlib
  target (`str.hpp`), and `--no-bigint` did not compile there (`int.hpp`).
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

## 8. Without libstdc++ (a note; only the measurements are done)

**The library itself is hardly there.** Of the 96 KB of `print("hi")`, 2 KB come from `libstdc++.a`:

| from the library | bytes | used by |
|---|---|---|
| the prime sizes and growth of a hash table | 1,342 | `std::unordered_set` in `report.cpp` |
| the red-black tree of `std::map` | 418 | `report.cpp` |
| `std::string`, a cold path | 126 | the runtime |
| `operator new` and `delete`, `std::nothrow` | 124 | `std::string`, `std::vector` |
| `std::__throw_length_error` and six like it | 62 | the same |
| the clocks (the VM only) | 90 | `time` |

**A link without it works.** 17 functions are missing, 20 with the VM. A trial file of 60 lines gave
them (not in the repository), and `print("hi")` and a test of classes, containers, floats and
exceptions printed the same: 91 KB instead of 96, 141 instead of 144. So size is a small reason.
The better ones:

- **Running out of C heap says so.** `std::__throw_bad_alloc` in newlib's build aborts without a word;
  one's own is the fatal error of section 7.
- **A toolchain without a built libstdc++ is enough,** which is the longest part of `toolchain.sh`: the headers stay
  needed.

**What does cost are the library's headers.** Their templates are 22 KB of `print("hi")`, compiled into the
runtime's own objects:

| | KB | where | what would replace it |
|---|---|---|---|
| `std::vector` | 6.5 | 18 files, 124 uses | arrays that grow, of the core; one body for each element size |
| `std::string`, `std::to_string` | 5 | 28 files, 731 uses | a text builder on the C heap, one type, no template |
| `std::stable_sort` | 4 | `report.cpp`, three element types | gone with the source map (below) |
| `std::map`, `std::unordered_set` | 2 | `report.cpp` alone | a sorted array; a list searched from its end |
| the rest (`std::pair`, iterators, algorithms) | 4 | | mostly goes with the first two |

Type traits, `std::variant`, `std::tuple`, `std::atomic`, `<bit>` and `<concepts>` are headers alone and
may stay: generated code names little else (`std::tuple`, `std::variant`, `std::pair` and the integer types).

**The source map first.** `report.cpp` finds a frame's Python line through the source map beside an
executable. A console has no such file, and yet the code that reads, sorts and searches it is some 11
KB of every program (counted by symbol, not by a link without it), and the only user of `std::map`, `std::unordered_set` and `std::stable_sort`. Leaving it
out with `SNAKEHEAD_MCU` should change no output there. The VM has its lines from the image and does not use it.

**How this meets the core in mini-C++** ([mini-cpp.md](mini-cpp.md)). It should not become a second runtime:

- The core is linked without a C++ library by its own rules (mini-cpp.md, section 7), so what moves
  into it needs nothing of this section. Strings, lists, dicts and the collector are the first to go.
- What stays in the C++ layer is templates over `gc::Ref<T>`, which use the headers that are free.
- What is left is `errors.cpp`, `report.cpp` and the formatting of `str.cpp`, which build text with `std::string`.
  They need one text builder: written once in the core's profile, used by hosted builds too.
- Generated code does not change.

**Proposed order,** each step measured: the source map left out (some 11 KB); the 17 functions in `bare/`, for
the message when the C heap ends; the text builder, with the core; then a test that links the GBA's
programs with `-nodefaultlibs`, which keeps the library out.

## 9. Worth supporting?

**The GBA: not as a target to promise, but worth keeping as a board.** It needs only packages of
the distribution, runs headless, and counts cycles, which QEMU does not: it shows what a change of the
collector or the runtime costs on a small core. Whether it can be more than that depends on point 1
of section 7. For games compiled code is what fits: at a tenth of its speed (an estimate from the
table, no game was run on the VM) the shooter would fill its frame.

**The PlayStation: an experiment to leave as it is.** The machine suits the runtime better (2 MiB,
three to four times the speed), but its toolchain has to be built, its emulator needs a changed
OpenBIOS, and its timings are the least certain. It showed that the runtime builds and runs on a
second 32-bit architecture without a change of its own.
