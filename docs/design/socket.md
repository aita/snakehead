# Sockets, TLS and HTTP

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-31) on Linux, in compiled programs and on the register VM. Written for Windows and macOS too, and
not tested there. What a program can use is in [stdlib.md](../stdlib.md); this says how it is made.

## 1. The layers

| Module | What it is | Over |
|---|---|---|
| `socket` | dynamic code: CPython's `Lib/socket.py` and the logic of `socketmodule.c` | `runtime/native/socket.cpp`, one function for each system call |
| `ssl` | dynamic code: `Lib/ssl.py` and the logic of `_ssl.c` | `runtime/native/ssl.cpp`, one function for each operation of OpenSSL |
| `socketserver`, `http.client`, `http.server`, `http.cookies`, `urllib.request`, `wsgiref` | dynamic code: CPython's, with typeshed's types on the public signatures | the two above |

A binding raises nothing: it gives a `native::Reply` (which failure, its number and text, the bytes), and the Python module raises
CPython's exception with CPython's message. `runtime/native/socket_vm.cpp` and `ssl_vm.cpp` have the same functions for the VM.

The enums are in typed modules, `snakehead_sockets` and `snakehead_tls`, so that typed code and dynamic code have the same members
(`Enum_twins`).

## 2. A thread that waits

A call that may wait runs under `threading::Blocked`: the thread counts as stopped, so a collection does not wait for it, and on the VM
the others take their turn. What it reads or writes is kept by a root for that time.

Each call is tried at once without waiting (`MSG_DONTWAIT`). Where it would wait, the thread waits in `poll()` for the socket and
for the time that is left of the timeout, and tries again. So:

- Ctrl+C ends a wait, as `poll()` is not begun again after a signal.
- A timeout is one time for the whole of a `sendall()`, as in CPython.
- A `close()` by another thread does not end a wait, as in CPython; use `shutdown()`.

`connect()` makes the socket non-blocking for its own time. `ssl` does the same with OpenSSL's `WANT_READ` and `WANT_WRITE`. A lock of the
connection lets one thread at a time into OpenSSL; the waits are without it, so that one thread may read while another writes.

`getaddrinfo()` and `getnameinfo()` cannot be ended before the system answers.

## 3. When OpenSSL is linked

The build links the system's OpenSSL 3 into a program that

- imports `ssl` or `urllib.request`, or
- names `HTTPSConnection`, `HTTPSServer` or `ThreadingHTTPSServer`.

The other programs, those with `http.client`, `http.server` or `wsgiref` alone, need no OpenSSL. `Syntax.Network_names` moves the three
names to a module of their own, `_http_tls`, before the imports are read.

Where the build finds no OpenSSL 3, it stops at the import that needs it: "https and TLS need OpenSSL 3, which was not found: install it (...)".

No sources are pinned: OpenSSL is to have the system's security updates. How it gets to Windows and macOS is **[Open]** (SPEC.md 10).

Certificates are checked by default, against the system's: OpenSSL's default paths, or Windows' certificate stores.

## 4. Classes with two bases

`class Server(ThreadingMixIn, HTTPServer)` has two bases with fields, which no other class may have. `Syntax.Network_names` makes a class
between: `HTTPServer` with the methods of `ThreadingMixIn` written into it.

## 5. An application of typed code

`wsgiref` is dynamic code and calls the application through an Any. A function that takes a `Callable` gets one made of the Any
(`Dyn_conv.argument_text`): it boxes its arguments, calls, and converts the result, which is a `TypeError` where it has another type.

Typed code reads the `environ`, a `dict[str, Any]`, by testing what it takes: `isinstance(stream, io.BufferedReader)` for `wsgi.input`.

The overloads of a dynamic standard module's method give their types to typed code: `getheader("X")` is a `str | None`.

## 6. Tests

`tests/cases/std_socket*.py`, `threads_socket.py`, `std_ssl*.py`, `std_socketserver.py`, `std_http_*.py`, `std_urllib_request.py` and
`std_wsgi*.py` talk to themselves over the loopback and are compared with CPython. The certificates of `std_ssl.py` are in it. The part
for IPv6 runs only where the machine has it.
