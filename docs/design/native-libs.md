# Standard modules over C libraries

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). Built: `zlib`, `sqlite3`, `hashlib`, `bz2`, `lzma`, `compression.zstd` and `ssl` ([socket.md](socket.md); the system's OpenSSL alone, no sources); not built:
`xml.parsers.expat` and `xml.etree`.

Modules that CPython writes over a C library
(`zlib`, `sqlite3`, ...) use that library here too, and are not ported to Python. A program that imports none
of them pays nothing: no code, no link flag, nothing to install.

## 1. One table

`compiler/ocaml/src/driver/native.ml` has one record for each library; nothing else in the driver knows a
library's name (`Stdmods.native_modules` has the modules'). For `zlib`: the modules that need it; the binding (`runtime/native/zlib.cpp`); a small test program;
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

**(a) where it is found, else (b)**, and one option to force either, `--c-libs=MODE` or
`c-libs` in `[build]`:

- `auto` (the default): the system's, else the sources, with one line that says so when it fetches.
- `system`: the system's, else an error. It never fetches.
- `static`: the system's `.a`, else the sources: the program needs no library where it runs.
- `source`: the sources, linked statically.

**Finding** is a test: the table's program is compiled and linked by this build's toolchain, with
pkg-config's flags, then the plain ones. A header without its library is "not found". It takes 0.1 s and is
done at each build that is not up to date; the flags and the version found are in the keys of the binding and the link,
and so is the text of each archive the test's link took (the linker's trace names them), which is an input of the build too.

**The sources** are fetched with `curl` and unpacked with `tar` (Windows 10 has both), not kept in the
repository (SQLite is 9 MB). The driver checks the archive's SHA-256 before it unpacks it; another archive is an
error. `SNAKEHEAD_NATIVE_SOURCES=DIR` has the archives for a machine without a network; with it set, the network is never asked.
The line that says so when it fetches names the version and the address. The objects go into the user's
cache beside the runtime's, compiled with `-O2` in a dev build too.

| Toolchain | `auto` |
|---|---|
| clang, GCC on Linux | pkg-config, `-lz`, the sources |
| clang on macOS | the SDK's, the sources (the CI has no macOS: not tested) |
| MSVC, clang on Windows | what `INCLUDE` and `LIB` lead to (vcpkg), the sources |
| Emscripten | its ports of zlib and bzip2, which it fetches itself; the sources for SQLite (its port is 3.39, of 2022) and liblzma |

**Licences.** Where the library's code is in the program (sources, a port, a static library, whether asked for or
named by a `zlib.pc`: the trace says which; where there is none, with MSVC, it is taken to be in), its licence is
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
binding and a table of its natives, as a host's glue is linked. `snakehead run FILE` of a program
that imports `zlib` builds such a `shvm` in a directory of its own. A plain `shvm`, a board's too, refuses the image
when it loads it: `this image needs the module zlib: build shvm with --native zlib`.

## 4. The binding

**Runtime C++ with `@cpp`, not `snakehead.ffi`**: ffi is for a project's own build files, it has no `Blocked`,
and the VM does not run it. C++ calls the library and gives back bytes, ints and a status; the classes,
checks and exceptions are Python in `stdlib/zlib.py`.

- **C's memory** (a `z_stream`, a `sqlite3 *`) belongs to a heap object, `native::Resource`, whose
  finalizer frees it. The Python object holds it in a private field of type `Any`; no `__del__` is needed. Any code
  can store into that field, so a binding checks what it gets back: another object is a `TypeError`.
- **An answer is one object**, `native::Reply`: what went wrong and its text, the bytes made, how much of the input is left.
  So two threads with one stream each have their own answer.
- **Long calls** (`deflate`, `inflate`, `sqlite3_step`, a commit) run under `threading::Blocked`, so other
  threads can stop the world. There the code reads only bytes that a `shadow::Kept` roots and writes only C's
  memory; the result becomes a `bytes` afterwards. A checksum of less than 64 KiB runs without it.
- **That a function waits** is said by `@cpp(..., waits=True)`, so that its callers have frames.
- **Two threads with one stream**: a mutex beside it, taken inside `Blocked` and let go before its end.
- **SQLite** is one call a function. A statement is in the connection's cache or a cursor's, never both, so no two
  cursors share one, and one whose cursor was dropped in the middle of its rows is finalized once the collector finds
  it; the finalizer only lists it, as it may wait for no lock. `Connection.close()` finalizes them all. A call that fails on a
  lock such a statement may hold (`SQLITE_BUSY`, `SQLITE_LOCKED`, `VACUUM`) makes a collection, and is made again if that ended one.
- **`stdlib/sqlite3.py` is dynamic code** (`# snakehead: dynamic`), so that parameters may be any tuple, list or dict.
- **Ctrl+C** is seen when the call returns, as in CPython.

## 5. The modules

In this order. Sizes are of the C files that are compiled, versions those CPython 3.14.6 names or newer.

| Module | Library, licence | C files | Debian's package | Emscripten's port | A console without an OS |
|---|---|---|---|---|---|
| `zlib` | zlib 1.3.2, Zlib | 0.9 MB | `zlib1g-dev` | yes | inflate (40 KB of state); deflate takes 268 KB |
| `sqlite3` | SQLite 3.53.4, public domain | 10 MB | `libsqlite3-dev` | an old one, not taken | no: it wants files |
| `hashlib`, `hmac` | HACL*, MIT | 0.7 MB | none | none | yes |
| `compression.zstd` | libzstd 1.6.0, BSD (or GPL-2.0, not taken) | 2.0 MB | `libzstd-dev` | none | decompression, with small windows |
| `bz2` | libbzip2 1.0.8, BSD-like | 0.2 MB | `libbz2-dev` | yes | no: 4 MB to decompress |
| `lzma` | liblzma 5.8.5, 0BSD | 1.3 MB | `liblzma-dev` | none | with small dictionaries |
| `decimal` | libmpdec 4.0.0, BSD-2-Clause | 0.6 MB | none in Ubuntu 24.04 | none | yes |
| `xml.parsers.expat`, `xml.etree` | Expat 2.8.1, MIT | 0.6 MB | `libexpat1-dev` | none | yes |

1. **`zlib`, whole**: `compress`, `decompress`, both objects (`unused_data`, `unconsumed_tail`, `eof`,
   `max_length`, `copy()`, `zdict`), `_ZlibDecompressor`, `crc32`, `adler32`, the constants, `error`. Data is `bytes`. Over it `gzip`'s
   `compress()`, `decompress()` and `GzipFile`; `zipfile` comes later.
2. **`sqlite3`**: `connect` (a path or `:memory:`), `execute`, `executemany`, `executescript`, parameters from a
   tuple, a list or a dict, the `fetch` methods and iteration, `description`, `rowcount`, `lastrowid`, `commit`,
   `rollback`, the context manager, `getlimit`, `setlimit`, `interrupt`, the exceptions with their codes. A row is an `Any`: a tuple, or what `row_factory` makes (`Row`). Not
   planned: what has SQLite call Python (`create_function`, hooks), adapters, `iterdump`. Later: `backup`, `Blob`.
   From the sources it is built as CPython's Windows build has it: `SQLITE_ENABLE_MATH_FUNCTIONS`, `_FTS4`, `_FTS5`, `_RTREE`, and
   `SQLITE_THREADSAFE=1`, SQLite's default; without `load_extension`. The system's has its own options, as under CPython.
3. **`hashlib`, `hmac`**: the HACL* files that CPython carries (MD5, SHA-1, SHA-2, SHA-3, BLAKE2, HMAC): plain C.
   Not OpenSSL, a large library for the same digests. They have no system package and no archive of
   their own: kept in the repository (`runtime/native/hacl`, 0.45 MB), compiled only for a program that imports the
   module, whatever `--c-libs` says. `hmac` is CPython's Python version over them; `pbkdf2_hmac` is in the binding.
   On x86-64 (clang and GCC) SHA-1 and SHA-256 use the processor's SHA instructions where a test when the program runs finds them
   (`snakehead_sha_x86.h`, Snakehead's own): 0.7 ns a byte for 6. MD5, SHA-512 and SHA-3 have their steps written out (`snakehead_blocks.h`).
   On Linux the system's OpenSSL does the blocks of SHA-512, and of SHA-1 and SHA-256 without such instructions, if the running system
   has one (`snakehead_openssl.h`: loaded with `dlopen` once a megabyte was hashed). No program needs it, and none is linked with it.
4. **`compression.zstd`, `bz2`, `lzma`**: the objects, the one-shot functions and the files.
   What reads and writes files is apart from the rest, as a program without files has no `io`: `_bz2`, `_gzip`, `_lzma` and
   `_zstd` have the objects and functions of bytes; `bz2` and the others add the file class and `open()`, and are taken from
   `stdlib/nofiles/`, without them, in such a program. The four file classes derive from one, in `compression/_streams.py`,
   whose reader holds what is decompressed and not read yet, as CPython's `io.BufferedReader` does over its reader.
   A filter of `lzma` goes to the binding as eleven numbers: its id, which options are given, the options; the binding
   fills in the others from the preset. liblzma's sources are compiled for one thread a stream and without the
   instructions that only some processors have (its CRC of large data is then slower than the system's).
   A dictionary of `compression.zstd` is owned by its `ZstdDict` and by each stream that uses it, as the collector frees
   them in any order. A zstd stream takes most of its memory at its first call: what it has grown by is counted then,
   for the collector's pace. libzstd from its sources has no threads of its own: `nb_workers` is refused, as its bounds
   (0, 0) say.
5. **`decimal`**: stays in Python (`stdlib/decimal.py`); libmpdec, which is much faster, is not taken for now.
6. **`xml.parsers.expat`, `xml.etree`**: Expat calls handlers, which are Python: the binding gathers the events of a
   piece of input in C's memory and Python goes through them after the call. `xml.etree` came first, without Expat: its scanner is Python with types
   (`stdlib/_snakehead_xml.py`), so that it needs no library on any system. Expat would come with `xml.parsers.expat`, or for speed: parsing takes 2.5 to 4 times CPython's time.

`ssl` (OpenSSL) waits for sockets. It would take the system's OpenSSL alone (its build is no list of C files, and
its security updates must be the system's), and the system's certificates.

## 6. Decided

- **D1.** `auto` may fetch, saying so in one line; with `SNAKEHEAD_NATIVE_SOURCES` set, never.
- **D2.** A `bytes` goes into an `Any` and out of it in typed code too, before `sqlite3`: BLOBs.
- **D3.** `sqlite3`'s rows are `Any`, as typeshed has them, so that `row_factory` and `Row` work: typed code tests
  `isinstance(row, tuple)` or `isinstance(row, sqlite3.Row)` first. (They were `tuple[Any, ...]` at first.)
- **D4.** The HACL* files are kept in the repository.
