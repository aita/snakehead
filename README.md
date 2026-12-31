# Snakehead

**Python at native speed.**

Snakehead compiles Python to C++20 and builds it into a native or WebAssembly program. Type hints are
optional: it infers the types, and code that has none to infer can be compiled as dynamic code.
The same `.py` file runs under CPython, with the same results.

> **Experimental.** The language, the command line and the host API may change between releases.

```python
from dataclasses import dataclass


@dataclass
class Sieve:
    limit: int

    def primes(self) -> list[int]:
        flags = [True] * (self.limit + 1)
        found: list[int] = []
        for n in range(2, self.limit + 1):
            if flags[n]:
                found.append(n)
                for multiple in range(n * n, self.limit + 1, n):
                    flags[multiple] = False
        return found


primes = Sieve(1_000_000).primes()
print(f"{len(primes)} primes, the last is {primes[-1]}")
```

```
$ python primes.py
78498 primes, the last is 999983
$ snakehead run primes.py --release
78498 primes, the last is 999983
```

## What it does

- **Ordinary Python.** Classes, dataclasses, generics, closures, generators, `async`, `match`, exceptions
  with CPython's tracebacks, integers of any size, and part of the standard library.
- **Hints where you want them.** Types are inferred for code without hints, and
  `snakehead annotate` writes them into the source. A module marked `# snakehead: dynamic` may use values
  of any type, as in CPython.
- **Differences are listed.** What Snakehead does not support is an error when the program is
  compiled. Where results differ from CPython's, [the differences](docs/differences.md) say how.
- **C and C++.** Call C libraries from Python, or embed compiled Python in a C++ program
  ([hosts](docs/hosts.md)).
- **Readable output.** `snakehead cpp` writes the C++, made to be read and debugged.

## Getting started

From 0.5, each [release](docs/getting-started.md#a-release) has files for Linux, macOS and Windows. Programs run on its own virtual machine as they are; to
compile them it needs a C++20 compiler: clang, MSVC, GCC 13 or later (Linux), or Emscripten for WebAssembly.

To build Snakehead from source, install OCaml 5.1 or later with [opam](https://opam.ocaml.org/) too:

```
git clone https://github.com/aita/snakehead
cd snakehead
opam install ./snakehead.opam --deps-only
dune build
dune exec snakehead -- run path/to/program.py
```

To build everything in one command, including the register VM that `snakehead repl` and
`snakehead vm FILE --run` use (otherwise built the first time one of them needs it):

```
python tools/build.py
```

`snakehead check` reports what a program would need changed, without building it.

## Documentation

- [Getting started](docs/getting-started.md) and the [tutorial](docs/tutorial.md)
- [Programs without type hints](docs/no-hints.md)
- [Commands](docs/usage.md), [options](docs/options.md) and [packaging](docs/packaging.md)
- [Is my library supported?](docs/libraries.md)
- [Common errors](docs/errors.md) and [differences from CPython](docs/differences.md)
- [C libraries](docs/ffi.md) and [C++ hosts](docs/hosts.md)
- [All pages](docs/index.md), and the [specification](SPEC.md)

## License

[MIT](LICENSE). The runtime and the standard library contain parts of other projects:
[notices](runtime/THIRD-PARTY-NOTICES.txt).
