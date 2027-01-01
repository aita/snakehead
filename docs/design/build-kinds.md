# The kinds of build and their packing

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-25). What is macOS's is written and not run; `.app` is tested in its structure only.
Windows' resources (section 7) are not built.

Two choices, one beside the other:
**what is inside** (sections 1 to 6) and **how it is packed** (`--pack`: a plain file, `.AppImage`, `.app`; section 7). The tables below
call the forms native, bytecode, bundle and wasm, as the option `--kind` did until 0.5 and the build directories still do.

## 1. The option

**Decided by the owner, 2026-12-31, built in 0.5**: there is no `--kind`, whose one word chose three things. Each has an option of its own, for `build`; the
project file's `[build]` and the source's comment have the same words.

| Form | Option | |
|---|---|---|
| native | (none), or `--native` over a project file that says another | compiled from C++ for this machine |
| bytecode | `--vm` | an image; it needs a shvm, as `ocamlc`'s output needs `ocamlrun` |
| bundle | `--vm --standalone` | as `ocamlc -output-complete-exe` |
| wasm | `--target=wasm` | another machine is a target, as Cargo's and Zig's; `--cc` names a C++ compiler for this one |
| a module that programs load | `--lib`, `--lib --vm` | as `ocamlopt -shared` and Go's `-buildmode=plugin` ([loading.md](loading.md)); compiled to C++ by default, as any build, which is not built yet; with `--vm` an image |

- **`run` and `test` use the VM**, and `--native` compiles to C++: they ask neither `[build]` nor the comment. `native = true` in `[run]` of the project file is for a program that the VM cannot run; `run --vm` takes it back. What the VM cannot run is an
  error that names `--native`; nothing is compiled to C++ unasked. A host's program does run on the VM, on a shvm built with the host's glue (`Vm_cmd.run`).
- **One form at a time**: two are two commands. `--pack` still takes several.
- The options of compiled C++ (`--release`, `--cc`, ...) are errors where the command line asks for the VM; in the comment and the project file they are passed over there.
- **`-o PATH`** is where the result goes, with what it needs beside it (`Kinds.deliver`); `--build-dir DIR` is where compiled files are kept.
- **Where** without `-o`: `build/bytecode/app.shbc`; `build/bundle-linux-x86_64/app`, the system read from shvm's header.
- `Commands` has the table of what each command takes: another option is an error, where it was passed over before.

## 2. What each takes

| | native | bytecode | bundle | wasm |
|---|---|---|---|---|
| To build it | a C++ compiler | nothing more | a shvm | Emscripten |
| To run it | nothing (`static-cxx = true`) | a shvm of its version | as native | node, a browser |
| For another system | no | the same file | that system's shvm | the same files |
| `threading` | yes | **error** | **error** | **error** |
| `snakehead.ffi` | yes | **error** | **error** | yes, linked in |
| A host | yes | **error** | yes, a shvm built with it | yes |
| C libraries ([native-libs.md](native-libs.md)) | yes | shvm with `--native NAME` | the same | Emscripten's ports of zlib and bzip2, the pinned sources of the others |
| Dynamic code | yes | yes | yes | yes |
| Files (0.3) | yes | yes | yes | node's; a browser's in memory |
| What the VM lacks | yes | **error** | **error** | yes |
| A traceback's lines from | `.snkmap`, a symbolizer | the image; no `<module>` above `main()` | the same | `.snkmap`, a symbolizer |

An **error** is the build's, at the import or call, and fails the whole list: `app.py:1:1: error: import of threading: a
bundle runs on the register VM, which has one thread` (today `import of _tiny: the VM has no snakehead.ffi: without --vm it is compiled to C++`).

**Measured** (Linux x86-64, 4 cores of a shared machine, clang 18, Emscripten 7.0.5 with node 22; `native` and `wasm`
with `--release --config 'profile.release.debug="none"'`; the program's file or files; the median of 21 runs of hello and of 5 of the others, the process's start included):

| | native | bytecode | bundle | wasm | CPython 3.14.6 |
|---|---|---|---|---|---|
| hello: size | 325 KB | 0.5 KB | 2.25 MB | 345 KB | |
| aobench: size | 448 KB | 60 KB | 2.31 MB | 456 KB | |
| hello: start to end | 2.3 ms | 3.1 ms | 4.5 ms | 38 ms | 24 ms |
| aobench 64 | 74 ms | 904 ms | 963 ms | 147 ms | 3166 ms |
| nbody 200000 | 27 ms | 328 ms | 356 ms | 93 ms | 1233 ms |
| bintrees 14 | 107 ms | 497 ms | 513 ms | 265 ms | 993 ms |

`native` here loads the system's C++ library, which the bundle has in it. The three are typed programs: dynamic code on the VM is
nearer to CPython's speed ([microcontroller.md](microcontroller.md), 9.8). `bytecode` ran on the shvm of the bundle.

## 3. bytecode

Today's `.shbc`, unchanged. A shvm takes exactly one image version (`image_version` in `vm.hpp`), with no promise between versions. The refusal names
both numbers, and `shvm --version` prints its own. An image's origin is not checked: running one is trusting it.

## 4. bundle

**The image is appended to a copy of shvm, and a slot in shvm's data says where**: a 16-byte mark, the image version,
the C libraries linked in, and the image's offset, size and digest, zero as built. The driver finds the mark, appends and fills it in,
with no tool of the target's system.

- **Not a trailer**: a cut or stripped bundle would look like a plain shvm and take the user's first argument for an image.
  With the slot it says that the program is damaged, status 2. A signature added after the image moves nothing.
- **The digest**, 64-bit FNV-1a, is checked at each start. It finds damage, not an attacker.
- **At the start**, an empty slot: `shvm IMAGE`, `shvm --repl`, as today. A filled one: shvm opens its own file (`/proc/self/exe`,
  `GetModuleFileNameW`, `_NSGetExecutablePath`) and runs the image; every argument is the program's.
- **Windows**: `signtool` afterwards, if wanted.
- **macOS**: an arm64 Mac runs only signed programs, and `codesign` refuses bytes outside every segment. The driver
  removes the linker's signature, appends the image, enlarges `__LINKEDIT` and its string table over it (PyInstaller's
  way), and runs `codesign -s -`. On another system it leaves the file unsigned and says so.

**Which shvm**: `--config 'vm.path="PATH"'`, else `SNAKEHEAD_SHVM`, else `path` in `[vm]`, else one shipped with the compiler (later), else one built with
`build.py --ship` (stripped, the C++ library linked in) and kept in the user's cache. One of another image version, or without a library the program needs, is an error of the build.

**A program with a host's C++ API** (`build(runner=...)` too, not `main=`) gets a shvm of its own: the driver writes the glue
that `build --vm` writes and builds shvm with it and the host's sources in `build/bundle-vm/`, which takes a C++ compiler.
With `path` in `[vm]` it is an error: that VM has not the host.

**shvm on Windows** is built with clang ([microcontroller.md](microcontroller.md), 9.15); macOS has its parts written, not compiled or tested.

## 5. A shvm for WebAssembly

Not a fifth kind: a `bundle` with that shvm. It would serve a page that loads code while it runs (a playground), and builds
without Emscripten; for one known program it is only slower. The collector scans the stack, and WebAssembly hides locals from
it. Not planned.

## 6. Notices

Every kind has `THIRD-PARTY-NOTICES.txt` beside it: an image holds standard modules' code, the others the runtime too.
A C library linked in adds its licence. Whoever ships the "one file" ships the text, or shows `third_party_notices()`.

## 7. Packing

`--pack=file|appimage|app`, `pack` in `[build]`, `file` the default, several with commas. Only `native` and `bundle` are packed, and
only for the system their executable is for (read from its header); anything else is an error. `build/pack/<kind>/` has the results.

**The project file** says once what every packing needs:

```toml
[application]
name = "Star Chart"
identifier = "org.example.starchart"
version = "1.2.0"
icon = "icon.png"
terminal = false
data = ["images", "levels/first.txt"]
```

Name, version and identifier are asked for by `app`; `appimage` asks for none. The icon is one PNG of 512 or 1024 pixels, which an
`.icns` file and an AppDir take as it is.

**Data files.** `data` is copied with its paths from the project's directory, and `__file__` is
where the module's source would be beside it, so `Path(__file__).parent / "images"` means the same under CPython and in every form:

| | the data's directory |
|---|---|
| file (`native`, `bundle`), `bytecode` | beside the executable, or the `.shbc` |
| appimage, app | `usr/share/NAME/`; `Contents/Resources/` |
| wasm | beside the `.js` (node); none in a browser yet |

**What `__file__` gives**, by one rule for every kind:

- `snakehead run`, and a plain `build` (the dev profile, not packed): the source's path, as CPython gives it. The data is the
  source tree's own. Copied elsewhere alone, such an executable still names that path: it is a build to work with, not to ship.
- `--release`, `bundle`, and anything packed: the place beside or inside the program where `data` was laid, found
  from the program's own file, wherever it was moved. The path on the build machine is never in it. Copied alone, without its data, it
  names the place beside itself, and opening a file there is a FileNotFoundError.

The current directory plays no part: it is `/` for an `.app`. `importlib.resources.files()` can follow over the same directory.

### .AppImage

A file of a small runtime and, behind it, a squashfs of the AppDir: `AppRun` (a link to `usr/bin/app`), `NAME.desktop`
(`Terminal=` from `terminal`), the icon, the data, and ffi's libraries in `usr/bin`, where the program looks for them. An ffi library's own
dependencies are not found there (no `$ORIGIN`, [hosts.md](../hosts.md)).

- **The runtime** is AppImage's type2-runtime, 0.9 MB, static. Its release 20251108 is pinned with a SHA-256 for each processor and fetched once,
  as the C libraries' sources are ([native-libs.md](native-libs.md)). It is MIT, but has
  musl, squashfuse, zstd, zlib, mimalloc and **libfuse (LGPL 2.1)** linked in: an AppImage adds these notices, the LGPL's text and where the
  sources are (type2-runtime's release, libfuse's version). The runtime is unchanged, and the program a separate one behind it, not
  linked with it. packaging.md says that whoever distributes the AppImage passes this on.
- **The squashfs**: `mksquashfs`, an error that names the package `squashfs-tools` where it is missing. Not appimagetool, which is one more download
  for little; a writer of our own could come later, to pack on Windows and macOS.
- **Without FUSE** (containers): `app.AppImage --appimage-extract-and-run`, or `APPIMAGE_EXTRACT_AND_RUN=1`. The runtime takes
  `--appimage-...` arguments for itself. (Tried by hand with the pinned runtime and a small program that opens its own file as a bundle does.)
- **glibc**: a program demands the build machine's, and an AppImage does not change that: the shvm built on Ubuntu 24.04 needs glibc 2.38.
  `static-cxx = true` helps with libstdc++ alone. So the driver prints the version that the executable demands, and the document says to build on
  the oldest system to be served, in a container. A `bundle` has the better answer: one shvm built once on an old system.

### .app

`Contents/Info.plist` (name, identifier, version, icon, `NSHighResolutionCapable`), `Contents/MacOS/app`, `Contents/Resources`. ffi's
libraries are in `Contents/MacOS` too: the program opens them by their path beside itself, so no `@rpath` or install name is needed.

- **A terminal program** has no terminal when Finder starts an `.app`: `terminal=True` with `--pack=app` is an error that says to ship the file.
- **Signing**: the driver signs ad hoc (`codesign -s -`), libraries first, then the bundle. Another Mac still warns about it. The Developer
  ID signature and the notarisation are the user's, as commands in packaging.md (`codesign --options runtime --timestamp`, `notarytool submit`,
  `stapler staple`). The compiler never asks for or holds a certificate or a password.
- **On Linux** the directory can be written, for a `bundle` with a macOS shvm, but there is no `codesign`: it is left unsigned, with the command
  to run on a Mac. `rcodesign` signs ad hoc on Linux by its documents; not tried, and not proposed as a dependency.
- **Not tested**: there is no Mac here or in the CI. Tests check the structure and the plist only, and the documents say so.

**Windows' resources** (icon, version) could come from the same data: a `.res` file that the linker takes, for `native`; a bundle needs an
editor of the executable's resource section. Proposed for later, not built.

## 8. Order

The kinds, `.AppImage`, which runs here, `.app`, then `__file__` and `data`: all built.

Decided: the word `pack`, with lists (and `kind`, until 0.5); the slot, not a trailer; shvm on Windows; an error first for a bundle with a host
(D3); data files by `__file__`; `mksquashfs` installed by the user; a terminal program as `.app` is an error.
