# Standard modules over C libraries

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

A design note for Snakehead 0.3. **Proposed**, but for this, which is decided: modules that CPython writes over
a C library (`zlib`, `sqlite3`, ...) use that library here too, and are not ported to Python. A program that
imports none of them pays nothing: no code, no link flag, nothing to install.

## 1. One table

`compiler/lib/driver/native.ml` has one record for each library; nothing else in the driver knows a
library's name. For `zlib`: the modules that need it; the runtime's binding (`runtime/native/zlib.cpp`); a small test program;
pkg-config's name and the plain flag (`-lz`); Emscripten's port (`-sUSE_ZLIB=1`); the sources (version,
addresses, SHA-256, C files, defines); the licence; how to install it.

Once a program is loaded its modules are known. For each library they need, the build finds it (section 2),
compiles the binding as one more object and adds the flags to the link. `runtime/src`, which every program
compiles, has nothing of it; a header of the runtime's has the declarations, and includes none of the library's.

## 2. Where the library comes from

| | (a) the system's | (b) pinned sources, built by the driver |
|---|---|---|
| To install | a `-dev` package on Linux; nothing on macOS (in the SDK) | nothing |
| Security updates | the system's | a new pin, and the program built again |
| Same version everywhere | no | yes |
| Network | no | once for each machine |
| First build (4 cores) | nothing | zlib 1.3 s, SQLite 28 s (one file); then cached |
| Windows, MSVC | no usual place | works |

**Proposed: (a) where it is found, else (b)**, and one option to force either, `--libs=MODE` or
`build(libs=MODE)`:

- `auto` (the default): the system's, else the sources, with one line that says so when it fetches.
- `system`: the system's, else an error. It never fetches.
- `static`: the system's `.a`, else the sources: the program needs no library where it runs.
- `source`: the sources, linked statically.

**Finding** is a test: the table's program is compiled and linked by this build's toolchain, with
pkg-config's flags, then the plain ones. A header without its library is "not found". It takes 0.1 s and is
done at each build that is not up to date; the flags and the version found are in the keys of the binding and the link.

**The sources** are fetched with `curl` and unpacked with `tar` (Windows 10 has both), not kept in the
repository (SQLite is 9 MB). The driver checks the archive's SHA-256 before it unpacks it; another archive is an
error. `SNAKEHEAD_NATIVE_SOURCES=DIR` has the archives for a machine without a network. The objects go into the user's
cache beside the runtime's, compiled with `-O2` in a dev build too.

| Toolchain | `auto` |
|---|---|
| clang, GCC on Linux | pkg-config, `-lz`, the sources |
| clang on macOS | the SDK's, the sources (the CI has no macOS: not tested) |
| MSVC, clang on Windows | what `INCLUDE` and `LIB` lead to (vcpkg), the sources |
| Emscripten | its ports of zlib, SQLite and bzip2, which it fetches itself; the sources for liblzma |

**Licences.** Where the library's code is in the program (sources, a port, a static library), its licence is
added to `THIRD-PARTY-NOTICES.txt` beside it and to `third_party_notices()`: zlib's own, a BSD one for bzip2, 0BSD for liblzma;
SQLite is in the public domain.

**When it is missing**, an error at the import, before any C++ is compiled. `snakehead check` and `cpp` look
for no library.

```
app.py:3:1: error: import of zlib: the library zlib was not found, and its sources could not be fetched (curl:
could not resolve host): install it (Debian, Ubuntu: apt install zlib1g-dev), or put zlib-1.3.2.tar.gz into the
directory that SNAKEHEAD_NATIVE_SOURCES names
```

## 3. The register VM

An image calls natives by name, so its format does not change. `runtime/vm/build.py --native zlib` links the
binding and a table of its natives, as a host's glue is linked. `snakehead vm FILE --run` of a program
that imports `zlib` builds such a `shvm` in a directory of its own. A plain `shvm`, a board's too, refuses the image
when it loads it: `this image needs the module zlib: build shvm with --native zlib`.

## 4. The binding

**Runtime C++ with `@cpp`, not `snakehead.ffi`**: ffi is for a project's own build files, it has no `Blocked`,
and the VM does not run it. C++ calls the library and gives back bytes, ints and a status; the classes,
checks and exceptions are Python in `stdlib/zlib.py`.

- **C's memory** (a `z_stream`, a `sqlite3 *`) belongs to a heap object, `native::Resource`, whose
  finalizer frees it. The Python object holds it in a private field of type `Any`; no `__del__` is needed.
- **Long calls** (`deflate`, `inflate`, `sqlite3_step`, a commit) run under `threading::Blocked`, so other
  threads can stop the world. There the code reads only bytes that a `shadow::Kept` roots and writes only C's
  memory; the result becomes a `bytes` afterwards. A shared `bytearray` is copied first. An input under 4 KiB runs without it.
- **That a function waits** is a list of names in `effects.ml` today; it becomes a word of the decorator,
  `@cpp(..., waits=True)`, beside `allocates=`.
- **Two threads with one object**: a mutex in the Resource, taken inside `Blocked` and let go before its end.
- **Ctrl+C** is looked for between blocks of output, and by SQLite's progress handler, which runs no Python.

## 5. The modules

1. **`zlib`, whole**: `compress`, `decompress`, both objects (`unused_data`, `unconsumed_tail`, `eof`,
   `max_length`, `copy()`, `zdict`), `crc32`, `adler32`, their `_combine` functions, the constants, `error`; of bytes and bytearrays.
2. **`sqlite3`**: `connect` (a path or `:memory:`), `execute`, `executemany`, `executescript`, parameters from a
   sequence or a dict, the `fetch` methods and iteration, `description`, `rowcount`, `lastrowid`, `commit`,
   `rollback`, the context manager, the exceptions with their codes. A row is a `tuple[Any, ...]`. Not
   planned: what has SQLite call Python (`create_function`, hooks), adapters, `iterdump`. Later: `backup`, `Blob`.
3. **`bz2`, `lzma`**: the objects and one-shot functions. Their file functions come with `gzip` and `zipfile`,
   which are Python over `zlib` and files.
4. **`hashlib`, `hmac`**: the HACL* files that CPython carries (MD5, SHA-1, SHA-2, SHA-3, BLAKE2, HMAC): plain C, MIT.
   Not OpenSSL, a large library for the same digests. They have no system package and no archive of
   their own, and are 0.8 MB: kept in the repository, compiled only for a program that imports the module.

## 6. To decide

- **D1. May `auto` fetch?** (a) Yes, with its one line; (b) only `source` and `static` fetch. *Recommended: (a)*, or
  `import zlib` does not work on Windows as it is.
- **D2. BLOBs.** Typed code cannot take a `bytes` out of an `Any` or put one in; dynamic code can. *Recommended*:
  allow it in typed code, as a step of its own before `sqlite3`.
- **D3. `row_factory`.** With it a row may be anything, but `fetchone()` has one static type. *Recommended*:
  `tuple[Any, ...] | None`, and `row_factory` left out at first, with an error that says so.
- **D4. HACL\* in the repository.** *Recommended: yes.*
