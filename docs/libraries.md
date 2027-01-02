# Is my library supported?

Three kinds of library, three answers.

## The standard library

These modules can be imported. Many are **partly** supported: [Standard modules](stdlib.md) says for each
what works, what takes fewer types and what is missing. `snakehead check` reports the first thing it
refuses.

`abc`, `argparse`, `array`, `base64`, `binascii`, `bisect`, `bz2`, `calendar`, `cmath`, `collections`, `colorsys`,
`compression.zstd`, `concurrent.futures`¹, `configparser`, `contextlib`, `copy`, `csv`, `dataclasses`,
`datetime`, `decimal`, `difflib`, `enum`, `errno`, `fnmatch`, `fractions`, `functools`, `gc`, `getopt`,
`glob`, `graphlib`, `gzip`, `hashlib`, `heapq`, `hmac`, `html`, `http`, `http.client`², `http.cookies`, `http.server`²,
`importlib` (`import_module`), `io`, `ipaddress`, `itertools`, `json`, `keyword`, `logging`, `lzma`, `math`,
`mimetypes`, `mmap`, `ntpath`, `operator`, `os`, `pathlib`, `pickle` (built-in types and plain classes so far), `posixpath`, `pprint`, `queue`¹, `quopri`,
`random`, `re`, `shlex`, `shutil`, `socket`², `socketserver`², `sqlite3`, `ssl`², `stat`, `statistics`, `string`, `struct`, `subprocess`
(not on Windows or WebAssembly), `sys`, `tempfile`, `textwrap`, `threading`¹, `time`, `tomllib`,
`traceback`, `typing`, `types`, `unicodedata`, `urllib.parse`, `urllib.request`², `wsgiref`², `xml.etree.ElementTree`, `zlib`

¹ Compiled programs only, not the register VM.
² Not on WebAssembly or the consoles. `ssl`, `urllib.request` and the HTTPS classes of `http.client` and `http.server` need OpenSSL 3
(`libssl-dev` on Debian), which no build downloads.

`bz2`, `compression.zstd`, `lzma`, `sqlite3`, `zlib` and `gzip` use a C library. The build takes the
system's where its development package is installed (`libsqlite3-dev`, `zlib1g-dev` and so on on Debian),
and otherwise downloads the sources and compiles them.

**Not there**, among others:

| Module | What to do |
|---|---|
| `asyncio` | threads with `concurrent.futures`; `async def` and `await` work with what a C++ host gives |
| `multiprocessing` | `concurrent.futures` |
| `ctypes` | [`snakehead.ffi`](ffi.md) |
| `unittest`, `doctest` | run the tests under CPython |
| `weakref`, `inspect`, `warnings`, `signal`, `ast`, `dis` | nothing in their place |
| `uuid`, `secrets`, `platform`, `zipfile`, `tarfile`, `email`, `zoneinfo`, `locale`, `select`, `tkinter`, `curses` | not yet |

## Packages from PyPI

Snakehead does not use what `pip` installed. It compiles source, so:

- A package with **C extensions** (NumPy and most of the scientific stack) cannot be used.
- A **pure Python** package can be compiled if it stays within what Snakehead supports. Many do not.
  Name the directory that holds it, in `snakehead.toml`:

  ```toml
  [build]
  paths = ["../venv/lib/python3.14/site-packages"]
  ```

  or in the variable `SNAKEHEADPATH`. `snakehead check` then says what in it is refused. A package found in `site-packages` is taken as
  [dynamic code](no-hints.md#dynamic-code), which does what CPython does. To have one checked as typed code instead, name it in an
  [`[[overrides]]`](options.md#some-modules-alone) with `mode = "snakehead"`.

## C and C++ libraries

- A C library: [Calling C](ffi.md). One file that CPython runs with cffi.
- A C++ library, or a program in C++ that runs Python code inside it: [Hosts](hosts.md).
