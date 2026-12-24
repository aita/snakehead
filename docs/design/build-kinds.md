# The kinds of build: native, bytecode, bundle, wasm

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

A design note for Snakehead 0.3. **Proposed**; nothing of it is built.

## 1. The option

`--kind=native|bytecode|bundle|wasm` for `build` and `run`, `build(kind=...)` in `snakehead.build`; `native` is the default.
A list builds several from one check: `--kind=native,bundle`, `kind=["native", "bundle"]`.

- **The word.** Dart has subcommands (`dart compile exe`), Go `-buildmode`, Rust `--crate-type`. Subcommands make no list,
  "target" means the system, and "form" is the header and module forms here. The documents' "shipping kind"
  (`--shipping`) becomes "a shipping build".
- **`--cc`** is `native`'s compiler. `--cc wasm` stays and means `--kind=wasm`; with another kind it is an error, as are the
  C++ path's options (`--release`, `--gc`, ...) where no kind asked for compiles C++.
- **Where**: `build/bytecode/app.shbc`; `build/bundle-linux-x86_64/app`, the system read from shvm's header.

## 2. What each takes

| | native | bytecode | bundle | wasm |
|---|---|---|---|---|
| To build it | a C++ compiler | nothing more | a shvm | Emscripten |
| To run it | nothing (`--static-cxx`) | a shvm of its version | as native | node, a browser |
| For another system | no | the same file | that system's shvm | the same files |
| `threading` | yes | **error** | **error** | **error** |
| `snakehead.ffi` | yes | **error** | **error** | yes, linked in |
| A host | yes | **error** | **error** at first (D3) | yes |
| C libraries (proposed) | yes | shvm with `--native NAME` | the same | Emscripten's ports |
| Dynamic code | yes | yes | yes | yes |
| Files (0.3) | yes | yes | yes | node's; a browser's in memory |
| What the VM lacks | yes | **error** | **error** | yes |
| A traceback's lines from | `.snkmap`, a symbolizer | the image | the image | `.snkmap`, a symbolizer |
| Size | step 4 | 1 to 60 KB | that and shvm's 1.8 MB | step 4 |
| Speed (one benchmark) | 0.06 s | 0.4 s, CPython's | the same | step 4 |

An **error** is the build's, at the import or call, and fails the whole list: `app.py:1:1: error: import of threading: a
bundle runs on the register VM, which has one thread: build it with --kind=native`. Start-up is measured in step 4.

## 3. bytecode

Today's `.shbc`, unchanged. A shvm takes exactly one image version (24 now), with no promise between versions. The refusal will name
both numbers, and `shvm --version` print them. An image's origin is not checked: running one is trusting it.

## 4. bundle

**The image is appended to a copy of shvm, and a slot in shvm's data says where**: a 16-byte mark, the image version,
the C libraries linked in, and the image's offset, size and digest, zero as built. The driver finds the mark, appends and fills it in,
with no tool of the target's system.

- **Not a trailer**: a cut or stripped bundle would look like a plain shvm and take the user's first argument for an image.
  With the slot it says that the program is damaged, status 2. A signature added after the image moves nothing.
  (Tried on Linux with clang, LTO and GCC, on a small program.)
- **The digest**, 64-bit FNV-1a, is checked at each start. It finds damage, not an attacker.
- **At the start**, an empty slot: `shvm IMAGE`, `shvm --repl`, as today. A filled one: shvm opens its own file (`/proc/self/exe`,
  `GetModuleFileNameW`, `_NSGetExecutablePath`) and runs the image; every argument is the program's.
- **Windows**: `signtool` afterwards, if wanted.
- **macOS**: an arm64 Mac runs only signed programs, and `codesign` refuses bytes outside every segment. The driver
  removes the linker's signature, appends the image, enlarges `__LINKEDIT` and its string table over it (PyInstaller's
  way), and runs `codesign -s -`. On another system it leaves the file unsigned and says so.

**Which shvm**: `--shvm PATH`, else `SNAKEHEAD_SHVM`, else one shipped with the compiler (later), else one built, stripped and kept
in the user's cache. One of another image version, or without a library the program needs, is an error of the build.

**shvm is for Linux only today.** Elsewhere its collector finds neither the stack nor the globals (`scan_host_ranges` in
`mini.cpp` is empty) and would free objects in use; `vm.cpp` uses weak symbols and `build.py` Linux's flags. That port is most of step 3.

## 5. A shvm for WebAssembly

Not a fifth kind: a `bundle` with that shvm. It would serve a page that loads code while it runs (a playground), and builds
without Emscripten; for one known program it is only slower. The collector scans the stack, and WebAssembly hides locals from
it. Not planned.

## 6. Notices

Every kind has `THIRD-PARTY-NOTICES.txt` beside it: an image holds standard modules' code, the others the runtime too.
A C library linked in adds its licence. Whoever ships the "one file" ships the text, or shows `third_party_notices()`.

## 7. To decide

- **D1.** The word `kind`, with lists; the slot instead of a trailer. *Recommended: yes.*
- **D2.** The port to Windows (clang first) opens step 3; macOS is written, not tested. *Recommended: yes*, or bundles are Linux's.
- **D3.** Bundles with a host: each needs a shvm compiled with it. *Recommended: an error first.*
