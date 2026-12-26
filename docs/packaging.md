# Packaging and platforms

## What a build can make

`snakehead build --kind=KIND program.py`, or `build(kind="KIND")` in `snakehead.build`:

| kind | what you get | where |
|---|---|---|
| `native` (the default) | an executable | `build/<compiler>-<system>-<profile>/` |
| `bytecode` | an image for the register VM, run with `shvm program.shbc` | `build/bytecode/` |
| `bundle` | one file: the register VM with your program in it | `build/bundle-<system>/` |
| `wasm` | WebAssembly and its JavaScript, run by node | `build/wasm-<profile>/` |

Several at once: `--kind=native,bytecode`. Add `--release` for what you ship.

`native` is the fastest and supports the most. `bytecode` and `bundle` need no C++ compiler on the machine
that builds, once there is an `shvm`, but the VM covers less of the language: no `threading`, no
[C libraries](ffi.md), no `--int 64`. A program that needs one of them gets an error from the build.

## What to give to someone else

**The executable and `THIRD-PARTY-NOTICES.txt`**, which every build writes beside it. The notices are the
licences of what is linked into your program; keep the two together.

Python is not needed where the program runs. On Linux a `native` program uses the system's C and C++
libraries (`libc`, `libstdc++`). Build with `--static-cxx` to link the C++ library into the program. A
program needs the `glibc` of the machine that built it, or a later one, so build on the oldest system you
serve. A `bundle` needs only the C library.

A build without `--release` is not one to move: it is not optimised, and it finds files beside your source
by their full path.

## Data files

Name them in `snakehead.build`, and read them as under CPython, by `Path(__file__).parent / "images"`:

```python
application(name="Star Chart", data=["images"])
```

A `--release`, `bytecode` or `bundle` build lays them beside the program. Ship them with it.

## One file for a desktop

- **Linux AppImage**: `--pack=appimage`. Needs `mksquashfs` (package `squashfs-tools`), and the network the
  first time. The name, version and icon come from `application(...)` in `snakehead.build`, all optional here.
- **macOS `.app`**: `--pack=app`. Untested on a Mac.

[Commands](usage.md#packing-a-program) has the details of both.

## Platforms

| Platform | State |
|---|---|
| Linux, clang or GCC 13+ | tested in CI |
| Windows, MSVC | tested in CI |
| Windows, clang | supported |
| WebAssembly (`--cc wasm`, needs Emscripten; run by node) | tested in CI |
| macOS | **not tested**: no build has run on a Mac |
| Microcontrollers and game consoles | experiments, on the register VM or cross-compiled ([Commands](usage.md#the-register-vm-and-the-repl)) |

Cross-compiling a `native` program from one desktop system to another is not provided. A `bundle` can be
made for another system from that system's `shvm` (`--shvm`).

`subprocess` is not there on Windows and WebAssembly yet: importing it raises `ImportError` when the program
runs.
