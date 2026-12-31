# Getting started

Snakehead compiles Python to C++20 and builds it into a program. Type hints are optional: it infers the
types. A program it accepts also runs under CPython, with the same results apart from the
[listed differences](differences.md). It supports much of Python, not all of it, and is experimental.

This page installs it and runs a first program. The [tutorial](tutorial.md) goes on to a release build.

## What you need

- To build Snakehead itself: [opam](https://opam.ocaml.org/) with OCaml 5.1 or later. A [release](#a-release) needs neither.
- CPython is optional. Where one is on the PATH, `check` also compares its syntax tree with Snakehead's.
- A C++20 compiler: clang++ (the default), MSVC, or on Linux GCC 13 or later. WebAssembly needs
  Emscripten.
- For the register VM (`run`, `test`, `repl`): Python and clang++ (or the compiler that `CXX` names). The virtual
  machine is built with them the first time. A release has it built already. Compiled programs do not need Python.

With another compiler than clang++, add `--cc msvc` or `--cc gcc` to `run` and `build` below. `--cc` does
not choose the VM's compiler.

## Installing

### A release

From 0.5, [a release](https://github.com/aita/snakehead/releases) has an archive for Linux (x86-64, arm64), macOS (Apple silicon) and Windows (x86-64); for Linux also a `.deb` and an `.AppImage`, and for
macOS an `.app` ([the files](releases.md#the-files)). Unpack an archive where you like and put its `bin` directory on the PATH; keep its files together. Its `README.md` says what that system needs.

```bash
tar -xzf snakehead-0.5.0-linux-x86_64.tar.gz
export PATH="$PWD/snakehead-0.5.0-linux-x86_64/bin:$PATH"
snakehead --version
```

### From source

```bash
opam init                    # once, the first time opam is used
eval $(opam env)             # in PowerShell: (& opam env) | ForEach-Object { Invoke-Expression $_ }
git clone https://github.com/aita/snakehead
cd snakehead
opam install ./snakehead.opam --deps-only
dune build
```

The compiler is `_build/default/compiler/ocaml/src/cli/main.exe`. It finds its runtime and its standard
library from where it is, so keep it in the tree and give it a short name, in bash or zsh:

```bash
alias snakehead="$PWD/_build/default/compiler/ocaml/src/cli/main.exe"
```

or in PowerShell:

```powershell
Set-Alias snakehead "$PWD\_build\default\compiler\ocaml\src\cli\main.exe"
```

The name lasts for that shell. Put the line, with the full path, in your shell's profile to keep it.

## A first program

Save this as `hello.py`, in any directory:

<!-- from: examples/hello.py -->
```python
def squares(n: int) -> list[int]:
    return [i * i for i in range(n)]


def main() -> None:
    print(sum(squares(10)))


if __name__ == "__main__":
    main()
```

It prints:

<!-- from: examples/hello.out -->
```
285
```

There are two ways to run it.

**On the register VM**, with no C++ build of your program. The quickest way to try something:

```bash
snakehead run hello.py
```

Built from source, the first time this builds the VM itself, which can take some minutes (`snakehead prebuild` does it beforehand); later runs start
at once. The VM supports less than the compiler does: what it lacks is an error that says `not supported by the VM yet`.

**Compiled**, to a native program, which runs faster:

```bash
snakehead run --native --release hello.py  # build and run
snakehead build hello.py --release         # build the optimised program (-o hello: into this file)
```

`build` prints where it put the program, for example `build/clang-18-linux-release/hello.exe` (the name
ends in `.exe` on every system). The first build also compiles the runtime and takes longer.

## When something is refused

```bash
snakehead check hello.py
```

`check` reports what Snakehead would not compile, without building anything. An error names the file, the
line and the column, and often says what to write instead:

<!-- from: examples/refused.err -->
```
refused.py:2:12: error: sum() of floats needs a float start: write sum(xs, 0.0) (of an empty list CPython gives back the int start, which a float cannot hold)
```

[Common errors](errors.md) lists more of them.

## Where to go next

- [Tutorial](tutorial.md): from a small program to a release build.
- [Programs without type hints](no-hints.md).
- [Is my library supported?](libraries.md)
- [Commands](usage.md) and [options](options.md).
