# Binding C libraries with cffi's API mode

Two libraries nearly every Linux system has, zlib and SQLite, bound as a cffi user binds them: a
build file with the C declarations, and a program that imports the module it names. The same files
run under CPython 3.14 with the real cffi and compiled by Snakehead, and print the same.

| file | what it shows |
|---|---|
| `zlib_build.py`, `squeeze.py` | arrays and out-parameters, a struct with hidden members (`z_stream`), `ffi.from_buffer` of a `bytes`, a slice of an array |
| `sqlite_build.py`, `database.py` | opaque types, pointers to pointers, a class that holds a cdata, hints of a cdata, rows given to a callback (`extern "Python"`), a function of the program's called from SQL, an error as an exception |
| `snakehead.build` | the build files, and where the libraries are (Linux only here) |

```bash
cd demos/bindings
snakehead run database.py                  # needs sqlite3.h and libsqlite3.so.0 (libsqlite3-dev)
snakehead run squeeze.py                   # zlib.h and libz.so.1 (zlib1g-dev)

python sqlite_build.py && python database.py   # under CPython, with cffi and a C compiler
python zlib_build.py && python squeeze.py
```

## Written otherwise than a cffi user might

What these programs avoid, as `snakehead.ffi` has no answer to it yet
([docs/hosts.md](../../docs/hosts.md)):

- **`ffi.gc(db, lib.sqlite3_close)`**: a handle is closed by the program (`with`, `finally`).
- **`ffi.new_handle` and `ffi.from_handle`**: the state of a callback is a variable of the module
  (`ROWS`).
- **A macro declared as a function** (`deflateInit`): the function it calls is declared
  (`deflateInit_`), with the arguments the macro adds.
- **A constant that is no integer** (`SQLITE_TRANSIENT`): `ffi.cast("sqlite3_destructor_type", -1)`.
