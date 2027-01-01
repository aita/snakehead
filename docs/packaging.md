# Packaging and platforms

## What a build can make

`snakehead build program.py`, with these options or the words of the same name in `snakehead.toml` (`vm = true` in `[build]`):

| | what you get | where |
|---|---|---|
| (none) | an executable, compiled from C++ | `build/<compiler>-<system>-<profile>/` |
| `--vm` | an image for the register VM, run with `shvm program.shbc` | `build/bytecode/` |
| `--vm --standalone` | a bundle, one file: the register VM with your program in it | `build/bundle-<system>/` |
| `--target=wasm` | WebAssembly and its JavaScript, run by node | `build/wasm-<profile>/` |
| `--lib --vm` | a module, or a package's directory, for [programs to load](usage.md#modules-loaded-while-a-program-runs) | `NAME.shbc`, beside the source |

`-o PATH` puts the result where you say, a file or a directory (one that is there, or `dist/`), with what it needs beside it: the lines of its
error reports, the notices, its data and libraries. A WebAssembly build is two files that name each other, so `-o` takes a directory for it. `--native` asks for the
first form where the project file says another. Add `--release` to an executable or a WebAssembly build that you ship; an image and a bundle
refuse it, as nothing of them is compiled from C++.

The first is the fastest and supports the most. The register VM covers less of the language: no
[C libraries](ffi.md), no `--int 64`; its threads [take turns](concurrency.md).

- **What the register VM does not have** (`snakehead.ffi`, a host, a construct it does not support yet)
  is an error of the build with `--vm`, before any file is written:
  `app.py:1:1: error: import of _tiny: the VM has no snakehead.ffi: without --vm it is compiled to C++`.
- **The options of compiled C++** (`--cc`, `--release`, `--threads=racy`...) are errors with `--vm`; in the project file and in the
  source's comment they are for the build that they concern.
- **A bundle needs no C++ compiler where there is a shvm**, and it is for the system its shvm is for:
  `snakehead build app.py --vm --standalone --shvm shvm.exe` on Linux makes `build/bundle-windows-x86_64/app.exe`. Without `--shvm`
  (or `SNAKEHEAD_SHVM`) the build makes one for this system, once, and keeps it in the cache; `python runtime/vm/build.py --ship -o DIR`
  makes one to give to `--shvm` (for Windows, there and with MSVC's libraries: MinGW is not supported for a program to distribute). It must run the images of this Snakehead (`shvm --version` names their version).
- **Standard modules over a C library** (`zlib`, `sqlite3`, `hashlib`...): the build makes a shvm that has them, with the library linked in,
  as in what `--pack` packs (`--c-libs=` says otherwise), and its licence in the notices. A shvm given with `--shvm` must have them
  (`runtime/vm/build.py --ship --native zlib`), or the build refuses it. So must the shvm that runs a `.shbc`.
- A bundle takes every argument as the program's, and checks its image at each start: a file that was cut, stripped (`strip`
  drops the image) or changed says that it is damaged and ends with status 2.
- **A bundle for macOS** runs on an Apple silicon Mac (macOS 15), where the CI tries one before a release. The build signs it ad hoc with `codesign`;
  made on another system it is not signed, and the build says the command to run on a Mac.

## What to give to someone else

**The executable and `THIRD-PARTY-NOTICES.txt`**, which every build writes beside it. The notices are the
licences of what is linked into your program; keep the two together.

Python is not needed where the program runs. On Linux an executable from C++ uses the system's C and C++
libraries (`libc`, `libstdc++`). Build with `--static-cxx` to link the C++ library into the program. A
program needs the `glibc` of the machine that built it, or a later one, so build on the oldest system you
serve. A bundle needs only the C library.

An executable built without `--release` is not one to move: it is not optimised, and it finds files beside your source
by their full path.

## Packing a program

`snakehead build --pack=PACK`, or `pack = "PACK"` in `[build]`, packs an executable from C++, or with `--vm --standalone` a bundle: `file` (the default) is
the executable as it is, `appimage` an `.AppImage` for Linux, `app` an `.app` for macOS, both in `build/pack/<kind>/`. Several with commas or in a list.
What a program says of itself is in the project file (all of it optional for `appimage`):

```toml
# True: a desktop starts it in a terminal

[application]
name = "Star Chart"
identifier = "org.example.starchart"
version = "1.2.0"
icon = "icon.png"
terminal = false
```

**`.AppImage`** (Linux, x86-64 and AArch64): one file that runs where it is put, `Star_Chart-1.2.0-x86_64.AppImage`.

- **To make one**: `mksquashfs` (the package `squashfs-tools`), and once the network: the build fetches AppImage's runtime
  (type2-runtime, release 20251108), checks its SHA-256 and keeps it in the cache. `SNAKEHEAD_APPIMAGE_RUNTIME=FILE` names that file on
  a machine without a network.
- **To run one**: nothing but FUSE; without it (in a container) `app.AppImage --appimage-extract-and-run`, or
  `APPIMAGE_EXTRACT_AND_RUN=1`. Arguments that begin with `--appimage-` are the runtime's.
- **glibc**: an AppImage does not carry it. The program needs that of the machine it, or its shvm, was built on, or a later one; the build
  prints which. To serve older systems, build on the oldest of them, in a container say.
- **The C++ library** is linked in, in an executable from C++ as with `--static-cxx`; a bundle always has it.
- **Libraries of `snakehead.ffi`** that are files are in it. Another library that one of them needs is not found there.
  A shared library file of `libraries` in `[host]` is an error, in an `.app` too: link the static one. One that the linker found by
  its name must be where the program runs, and the build names it.
- **Licences: whoever distributes the AppImage passes on `THIRD-PARTY-NOTICES.txt`**, which is beside it and inside it
  (`usr/share/doc/`). AppImage's runtime is a program of its own at the front of the file, and has libfuse linked in, under the
  LGPL 2.1: the notices have that licence's text and say where the sources of the runtime and of libfuse are.

**`.app`** (macOS): the directory `Star Chart.app`. **No Mac has run one**: there is none where Snakehead is developed or in its CI, and
the tests check only its files and its `Info.plist`. A native build on macOS is as untested.

- It needs `name`, `identifier` and `version` (one to three numbers with dots) of `[application]`; the icon becomes an `.icns` file.
- `terminal=True` is an error: a program that the Finder starts has no terminal. Ship the executable itself.
- The libraries of `snakehead.ffi` that are files are beside the executable, in `Contents/MacOS`. The reports of a program from C++ have no Python lines.
- **Signing.** On a Mac the build signs it ad hoc, without a certificate, which an arm64 Mac needs to start it at all; another
  Mac still warns of an unknown developer. On another system (a bundle with a macOS `shvm`) it is left unsigned, and the build prints
  the command to run on a Mac. The build never asks for a certificate or a password. With a Developer ID of your own, sign the
  libraries first in the same way, then:

```bash
codesign --force --options runtime --timestamp --sign "Developer ID Application: NAME (TEAM)" "Star Chart.app"
ditto -c -k --keepParent "Star Chart.app" chart.zip
xcrun notarytool submit chart.zip --keychain-profile PROFILE --wait
xcrun stapler staple "Star Chart.app"
```

**Data files.** `data = ["images", "levels/first.txt"]` in `[application]` names files and directories, from the project file's
directory. The program finds them as under CPython, `Path(__file__).parent / "images"`, by what `__file__` is:

- `snakehead run` and a dev build: the source's own path, absolute, as CPython gives it. Nothing is
  copied, and such a build is not one to move.
- A build to be moved (`--release`, `--vm`, and what is packed): the place where the source would be beside the data,
  which the build lays beside the executable (or the `.shbc`, or the `.js`), in an `.AppImage`'s `usr/share/<program>` or in an `.app`'s
  `Contents/Resources`. The program finds it from its own file, wherever that was moved. Ship the data with it: without
  it, opening a file is a FileNotFoundError that names the place. An executable in a `bin/` looks in `../share/<program>` first, where
  there is one, as an installed program does.
- The path on the build machine is not in what is built to be moved, but for an executable's debug information: `--debug=none` leaves
  that out.
- `wasm` in a browser: `__file__` is in the root of Emscripten's own file system, and the build puts no data there.

## Platforms

| Platform | State |
|---|---|
| Linux, clang or GCC 13+ | tested in CI |
| Windows, MSVC | tested in CI |
| Windows, clang | supported |
| WebAssembly (`--target=wasm`, needs Emscripten; run by node) | tested in CI |
| macOS 15, Apple silicon, Xcode's clang | the files of a release are tried in CI, with some programs; the whole test suite has not run there |
| Microcontrollers and game consoles | experiments, on the register VM or cross-compiled ([Commands](usage.md#the-register-vm-and-the-repl)) |

Cross-compiling an executable from C++ from one desktop system to another is not provided. A bundle can be
made for another system from that system's `shvm` (`--shvm`).

`subprocess` is not there on Windows and WebAssembly yet: importing it raises `ImportError` when the program
runs.
