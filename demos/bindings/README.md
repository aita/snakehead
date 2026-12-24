# Binding C libraries with cffi's API mode

Two libraries nearly every Linux system has, zlib and SQLite, bound as a cffi user binds them: a
build file with the C declarations, and a program that imports the module it names. The same files
run under CPython 3.14 with the real cffi and compiled by Snakehead, and print the same.

| file | what it shows |
|---|---|
| `zlib_build.py`, `squeeze.py` | arrays and out-parameters, a struct with hidden members (`z_stream`), a macro declared as a function (`deflateInit`), `ffi.from_buffer` of a `bytes`, a slice of an array |
| `sqlite_build.py`, `database.py` | opaque types, pointers to pointers, a class that holds a cdata, hints of a cdata, rows given to a callback (`extern "Python"`) whose state is a handle's (`ffi.new_handle`), a constant that is a pointer, a function of the program's called from SQL, an error as an exception |
| `snakehead.build` | the build files, and where the libraries are (Linux only here) |

```bash
cd demos/bindings
snakehead run database.py                  # needs sqlite3.h and libsqlite3.so.0 (libsqlite3-dev)
snakehead run squeeze.py                   # zlib.h and libz.so.1 (zlib1g-dev)

python sqlite_build.py && python database.py   # under CPython, with cffi and a C compiler
python zlib_build.py && python squeeze.py
```

## What ends C's objects

`ffi.gc(db, lib.sqlite3_close)`, `ffi.gc(statement, lib.sqlite3_finalize)` and `ffi.gc(stream,
lib.deflateEnd)` name the function that ends each. A `with` calls it at its end; a connection that the
program drops is closed by a later collection, or when the program ends
([docs/hosts.md](../../docs/hosts.md)).
