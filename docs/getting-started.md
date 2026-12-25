# Getting started

Snakehead compiles Python to C++20 and builds it into a native or WebAssembly program. Type hints are
optional: it infers the types, and code that has none to infer can be compiled as dynamic code. A program it accepts also runs under CPython, with the same results apart from the
[listed differences](differences.md). It is experimental.

## What you need

- [opam](https://opam.ocaml.org/) with OCaml 5.1 or later.
- A C++20 compiler: clang++ (the default), MSVC, or on Linux GCC 13 or later. WebAssembly needs
  Emscripten.
- CPython is optional. Where one is on the PATH, `check` also compares its syntax tree with
  Snakehead's.

## Building the compiler

```bash
git clone https://github.com/aita/snakehead
cd snakehead
opam install . --deps-only
dune build
```

The commands below are typed in the `snakehead` directory, where `dune exec snakehead --` runs the
compiler you built. The compiler itself is `_build/default/compiler/ocaml/src/cli/main.exe`.

## A first program

Save this as `hello.py`:

```python
def squares(n: int) -> list[int]:
    return [i * i for i in range(n)]


def main() -> None:
    print(sum(squares(10)))


if __name__ == "__main__":
    main()
```

Check it, run it, and build the optimised executable:

```bash
dune exec snakehead -- check hello.py
dune exec snakehead -- run hello.py
dune exec snakehead -- build hello.py --release
```

`run` builds and then runs the program; arguments for it go after `--`. `build` leaves the
executable in `build/`, in a directory named after the C++ compiler and the profile. Without
`--release` you get the `dev` profile: not optimised, quick to build, for editing and testing.

## When something is refused

Snakehead does not support all of Python. What it does not support is an error when the program is
compiled, with the file, the line and the column:

```
hello.py:3:5: error: ...
```

The message says what was refused, and often what to write instead.
[Differences from CPython](differences.md) lists what is missing, under "Not yet", and where a
compiled program behaves differently. A warning marked `[cpython-diff]` points at such a place in
your own code and has a hint line that says how to write it.

## Type hints

Code without hints is compiled as if the hints were written: Snakehead infers them. `annotate`
writes them into your source; `--diff` shows the change first without making it.

```bash
dune exec snakehead -- annotate --diff hello.py
dune exec snakehead -- annotate hello.py
```

## The REPL

```bash
dune exec snakehead -- repl
```

It is a prototype, made for microcontrollers first: each chunk you type is compiled on your machine
and run by a small register VM, which covers only part of the language. See
[The register VM and the REPL](usage.md#the-register-vm-and-the-repl).

## Where to go next

- [Building and running](usage.md): every command and option.
- [Programs of several modules](modules.md).
- [Standard modules](stdlib.md): what of CPython's library is supported.
- [Hosts and C libraries](hosts.md): calling C, and embedding compiled Python in a C++ program.
- The language as implemented, starting with [types and functions](types.md).
