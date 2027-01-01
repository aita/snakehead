# iOS and Android

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: the order is decided; steps 1 and 2 are written** (2026-12-31), not run on a Mac, a phone or in the CI yet (section 10). Marks: **run** was run, on this machine or GitHub's (section 9); **read** is from the
linked document; *est.* is a guess. What is recommended is **[Proposed]**, but for section 8's **[Decided]**.

**In short.** The runtime is nearly there: with a wrapper around clang and no change to the runtime, programs of the corpus print what CPython prints
on arm64 Linux, in Android's emulator, on a Mac and in the iOS simulator (**run**). Missing are a library as a kind of build, a target in
the driver, and about ten small places in the runtime. **No Snakehead program has run inside an app yet, and nothing on a phone.**

## 1. What is delivered

| | Android | iOS | Written by the user |
|---|---|---|---|
| **A library** in someone's app | an AAR: `libapp.so` for each processor, a Kotlin class, the C header (Prefab) | an XCFramework: a static library for device and simulator, the header, a module map | the app |
| **A whole app** | a Gradle project | an Xcode project | Python alone |

**The library first.** The whole app is that library in a project we write, plus a screen, and Snakehead has no toolkit for one. A library is useful
without it: rules, parsers, simulations, a game's scripts. Kotlin and Swift do what the system is best reached with.

- **The interface is C**, written by the compiler for what the project file names (`build --lib=c`; `[lib]` with `type = ["c"]` and `export = ["app.score"]` in `snakehead.toml`): a function for each, a start
  function that runs the modules' tops, and a status with the exception's type and text in place of an exception. Numbers, `bool`,
  `str` and `bytes` (pointer and size) first; objects as handles later. Swift reads the header as it is. For Kotlin the compiler writes the JNI functions and a class from the same list. What exists
  to build on is C++ and by name, `modules` in `[exports]` ([hosts.md](../hosts.md)).
- **The system's functions**: a **host** for JNI and Objective-C (a header with C++ types, its body `.cpp` with the `JavaVM`, or `.mm`), as every host is made today;
  **`snakehead.ffi`** for what is plain C (the NDK's libraries, SDL, one's own C). JNI through ffi would leave references and threads' attachment to the user: not proposed.
- **The whole app**, after it: `--pack=gradle` and `--pack=xcode` write a project once, which is then the user's. An entry for SDL3, whose own templates start `main()`
  ([Android](https://github.com/libsdl-org/SDL/blob/main/docs/README-android.md), [iOS](https://github.com/libsdl-org/SDL/blob/main/docs/README-ios.md)), and one for a plain view that shows the program's text.

## 2. The toolchains

| | Android | iOS |
|---|---|---|
| Compiler | the NDK's clang and libc++ (**run**: r30, clang 21) | Xcode's (**run**: 16.4, clang 17); needs a Mac |
| Processors | `arm64-v8a`; `x86_64` for emulators | arm64, device and simulator |
| Lowest system | **API 29** (Android 10). 28 compiles; 26 lacks `posix_spawn` and `getentropy` (**run**). From 29 on threads' variables are the linker's own and not emulated (from memory: the NDK's page could not be opened) | **16.0** is what was run. The runtime uses no `<format>`, `atomic::wait`, float `to_chars` or `<filesystem>`, which need 14.0 or 16.3 ([Apple](https://developer.apple.com/xcode/cpp/), **read**), so lower should do; not compiled |
| C++ library | static: "JNI libraries distributed with Java AARs must not use the shared runtime" ([NDK](https://developer.android.com/ndk/guides/cpp-support)) | the system's |
| Pages | 16 KiB, asked of apps for Android 15 and later; the default from NDK r28 ([Android](https://developer.android.com/guide/practices/page-sizes), **read**) | 16 KiB |

**The driver** decides by the machine it runs on (`elf` asks `uname`; a Mac's build directory is called `clang-17-linux-dev`). It needs a target: `--target=android-arm64|android-x86_64|ios|ios-simulator`,
which gives the compiler, flags, linker, lowest version and C libraries. This is the same step that cross-compiling to arm64 Linux needs. A shared library needs `-fPIC` in every unit, ffi's C too
(without it the link fails on the threads' variables, **run**), and a list of exported names: 1.72 MB without it, 0.31 with (**run**).

### The runtime, place by place

| What | Android | iOS | To do |
|---|---|---|---|
| **Reserving 256 GiB for the heap** | works (**run**: 1 TiB in one piece) | works in the simulator's system, macOS (**run**). A device gives less: Apple states no figure, developers report from 2 to some 50 GB with the [entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.kernel.extended-virtual-addressing) | it halves its request down to 1 GiB already. Ask for less on iOS (16 GiB), and measure on a device |
| **Giving memory back** (`MADV_DONTNEED`) | as on Linux (**run**) | **leaves the bytes as they were** (**run**, macOS), while the collector counts on zeroes in pages it takes again (`space.inc`, `take_block`). A program made to provoke it stayed right, also on Linux with `madvise` doing nothing; that is no proof | macOS too: map the pages anew (`mmap` with `MAP_FIXED` gives zeroes, **run**), and time it. Before macOS is called supported |
| **16 KiB pages** | right (**run**, a 16 KiB emulator): the collector gives back whole 64 KiB pages | the same | none. `mmap.madvise` of a program at 4 KiB is an `OSError` there |
| **Memory warnings** | `onTrimMemory` | `didReceiveMemoryWarning` | a host function that collects and gives back what is kept for reuse (up to 80 MiB); `snakehead_collect_within` does not |
| **Stacks** | main 8 MiB (**run**) | main 1 MiB, others 512 KiB ([Apple](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/Multithreading/CreatingThreads/CreatingThreads.html), 2014) | `threading` asks for 8 MiB itself; a job's worker takes the system's 512 KiB (1 MiB on Android): the same call there. The stack check holds on any size; a generated start function runs script code on a thread of its own |
| **Polls, no C++ exceptions, no RTTI** | nothing special | nothing special | none |
| **SIGINT, exit** | under a host none is caught | the same | an app never ends its process: a `SystemExit` is a status. Never install a handler for SIGSEGV: Java's runtime has its own |
| **Fatal reports** | calls a shell for `llvm-symbolizer` | has no stack walk on macOS or iOS at all | print addresses and the library's build id; section 5 |
| **Source text in tracebacks** | works with `.snkmap` beside the program (**run**) | the lines are right, their text is missing, on macOS as well (**run**): the path is asked for on Linux and Windows only | put the texts in the library, for both |
| **Random source** | `getentropy` from API 28 | no `<sys/random.h>` in the SDK: a program with files does not compile (**run**) | `arc4random_buf` |
| **Files** | `copy_file_range` only from API 34: does not compile below (**run**). No hard links (**run**) | works on macOS (**run**) | a guard. The start function takes the app's directories: `HOME`, `TMPDIR`, `chdir`, and `set_program_place()` for `__file__`; data files lie in an APK, unpacked at the first start |
| **stdout** | goes nowhere | goes to Xcode alone | the default sink of a library: logcat, `os_log` (`set_stream_sink` exists) |
| **Locale, time zones** | the runtime reads no locale; `localtime_r` ran, in UTC only | the same | test another zone |
| **`subprocess`** | runs from adb (**run**). An app may not `execve` files of its own directory ([Android 10](https://developer.android.com/about/versions/10/behavior-changes-10)), and new system calls may be fatal there | none | `ImportError`, as on Windows |
| **`ffi.dlopen`** | works | `OSError` already | none |
| **Suspension** | the process is frozen | about 5 seconds after leaving (SDL's page), then frozen | none for the collector: all threads stop together and go on. Waits with a timeout may end at once after it |
| **C libraries** | none of `c-libs = "system"` but zlib | the simulator's zlib differs from CPython's in one line of `std_zlib` (**run**) | `c-libs = "source"` the default |

## 3. The VM

It is built for arm64 Linux, 2.8 MB, and runs 22 programs of its tests (**run**, emulated). In an app its image is a resource, read into memory. On iOS it only interprets, as it does wherever the JIT is off;
so it does on Android, until the arm64 JIT of 0.5.

**What the stores allow** (**read**; a lawyer's question in the end):

- **Apple**: an app "may not download, install, or execute code which introduces or changes features or functionality of the app"
  ([2.5.2](https://developer.apple.com/app-store/review/guidelines/#software-requirements)). The [license](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/#b331), 3.3.1 B,
  lets interpreted code be downloaded if it does not change the app's primary purpose, bypass the system's security or make a store. Guideline 4.7 adds rules for plug-ins and mini apps.
- **Google**: no `dex`, JAR or `.so` from elsewhere; interpreted code loaded at run time (Python is named) must not enable violations
  ([policy](https://support.google.com/googleplay/android-developer/answer/9888379), from search results: the page could not be opened).

So: images **in the app** are free of all this. **Mods a user picks** and small **updates** (a rule, a level) are defensible, verified when loaded ([loading.md](loading.md)); replacing the app by download is not, and no such feature is made.

## 4. Tests without devices

**Run**: Android's emulator with KVM on `ubuntu-24.04`, up in 15 to 30 seconds, and the simulator on `macos-15`. `corpus_test.py` ran unchanged: the wrapper leaves, in the program's place, a script that calls `adb shell` or `simctl spawn`.

| job (41 programs of the corpus) | minutes | equal to CPython, of those that can run |
|---|---|---|
| Linux arm64 (`ubuntu-24.04-arm`), with 36 threaded programs in release | 16 (12 of tests) | all |
| Android 15, 16 KiB pages; Android 10 | 10 each (3 of tests) | 36 of 38, each: a hard link refused (on Android 10 also a link's size); a directory that the test script did not make. Android 10 with a stand-in for `copy_file_range` |
| macOS and the simulator, one job | 21 (10 of tests) | macOS: the output of all 38, four reports without source text. Simulator: 30 of 38; 7 do not compile (`sys/random.h`), one is zlib's |

The compiler is 3 to 7 of each job's minutes; it can come from the job that builds it. **Proposed for [the CI's tiers](https://github.com/aita/snakehead/blob/claude/04-ci-tiers/docs/design/ci.md)**: arm64 Linux and one Android each night (*est.* 15 minutes
together), macOS and the simulator weekly (*est.* 15). None on a push. **A Mac runner is not certain**: in two of the three runs GitHub gave none and dropped the job after 18 minutes ("capacity constraints").
These runners are free for a public repository, five Macs at once ([GitHub](https://docs.github.com/en/actions/reference/limits), from search results).

**Only a device shows**: how much address space and memory iOS gives, speed and pauses on slow cores, heat, suspension, signing. arm64's memory order is tested on the Linux runner.
**With a phone the owner would**: Android, turn on USB debugging and run one script; iPhone, a Mac with Xcode and a free Apple ID (a paid one for TestFlight), and start a test app that we write. An hour each, *est.*, twice: at step 4 or 5 and before a release.

## 5. Debugging

- **A traceback** has its lines in every build, as constants. An exception that leaves an exported function is its status and goes to the log.
- **A fatal error or a crash** gives addresses. The build keeps the unstripped library beside the stripped one (`.dSYM` on iOS); `snakehead symbolize`, which does this for WebAssembly, takes a log and that file. Android's own `ndk-stack` and the stores' reports take the same files.
- **lldb** is what Android Studio and Xcode use. `runtime/debug/snakehead_lldb.py` should load in both; not tried.

## 6. Size and start

**Run**, release without debug information, arm64: `print("hello")` as an Android library 309 KB (134 packed), with `opt-level = "s"` 266 (118); aobench 407 (186). As an iOS executable 470 (174) and 533 (210).
With files and threads *est.* 0.6 to 1 MB; with the VM about 3 MB more. hello takes 2.3 ms on desktop Linux from start to end; on a phone *est.* 5 to 15 ms, beside the 200 and more of any app.

## 7. Steps

0.4 takes none. The first three serve macOS and arm64 Linux as well.

| | Step | Size (*est.*, lines) | Version | Alone it gives |
|---|---|---|---|---|
| 1 | **arm64 Linux in the CI**, nightly | 50 | 0.5, or any time | arm64 Linux supported; the ground for the JIT |
| 2 | **The runtime's places**: zeroed pages on Darwin, the random source, `copy_file_range`, workers' stacks, `.snkmap`'s path; macOS in the weekly CI | 200 | 0.5 | macOS supported |
| 3 | **A target in the driver**; `build --lib=c`: exports, C header, status, sinks, directories, `-fPIC` | 1,200 | 0.5 or 0.6 | a C library from Python on every desktop too |
| 4 | **Android**: the NDK, JNI and the Kotlin class, the AAR, a test app in the emulator | 700 | 0.6 | the first phone |
| 5 | **iOS**: Xcode's clang, the XCFramework, a Swift test | 500 | 0.6 | the second |
| 6 | Memory warnings, `symbolize` for both, sizes in the CI | 300 | 0.6 | what a shipped app needs |
| 7 | The VM and loaded images in a library | 200 | after 6 | mods |
| 8 | **Whole apps**: the two projects, SDL3, data files | 800 | later | Python alone |

**Shared**, done once in 1 to 3: arm64, 16 KiB pages, output, directories, exports, status. Android comes before iOS as its emulator runs on every Linux runner and needs no Mac.

## 8. Decided, and open

1. **[Decided]** (2026-12-26) The library before the whole app, with a C interface that the compiler writes (section 1).
2. **[Decided]** (2026-12-26) Android before iOS; API 29 and iOS 16 the lowest.
3. **[Decided]** (2026-12-26) Prepared in 0.5 (steps 1 and 2), supported in 0.6 (steps 4 to 6); step 3 comes between them, in 0.5 if there is room.
4. **[Open]** Whether macOS becomes a supported system with step 2.
5. **[Open]** Which devices there are to test on (an Android phone, an iPhone, a Mac, an Apple developer account). Until there is one, iOS is "simulator only".

## 9. What was run

This machine: 146 programs of the corpus for arm64 Linux under `qemu-user`, all equal, and the VM. GitHub: three runs
([1](https://github.com/aita/snakehead/actions/runs/51933494086): arm64, macOS, the simulator; [2](https://github.com/aita/snakehead/actions/runs/51936862011): sizes only;
[3](https://github.com/aita/snakehead/actions/runs/51939001107): Android); the job and its scripts are in commit `16a21d57d`, taken out after it.
**Not done** then: the runtime compiled for iOS below 16; an app in the simulator; a Snakehead program in an Android app (a small C++ probe loaded and returned there, the program's library did not link for want of `-fPIC` in ffi's C).

## 10. Steps 1 and 2, as built

| place | now | checked |
|---|---|---|
| arm64 Linux in the CI | the jobs `arm64` (each night) and `corpus-arm64` (every third); `macos`, on Sundays in a run of its own | the plan alone (`tests/ci_test.py`): **no run of them yet** |
| memory given back (`os_discard`, `space.inc`) | on Apple's systems the pages are mapped anew, else cleared | that code on Linux in place of `madvise`: the collector's 142 tests; compiled for macOS. Not timed on a Mac |
| address space on iOS | 16 GiB asked for at first | not compiled |
| random bytes | `arc4random_buf` on Apple's systems (the hashes' secret, `os.urandom`), no `sys/random.h` | compiled for macOS |
| `copy_file_range` | on Android from API 34 on alone | not compiled: no NDK here |
| a job's workers | 8 MiB of stack on Apple's systems and Android, as a thread of `threading` | compiled for macOS |
| source text in tracebacks | `.snkmap` found beside the program on Apple's systems | compiled for macOS |

Left for the later steps: memory warnings, `subprocess` as an `ImportError`, the outputs' sinks, the texts inside a library.
