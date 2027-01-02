# Options

An option can be given on the command line, in a comment at the top of a file, or in the project file
`snakehead.toml`. The command line wins over the comment, and the comment over the project file. Only [`mode`](#the-language-mode) is otherwise:
what a file says of itself holds.
Any setting of the project file can be given for once on the command line: [`--config`](#for-once).
[Commands](usage.md) lists the commands.

## In the source

<!-- from: examples/options.py -->
```python
# snakehead: mode=python, pedantic
# snakehead: gc=mini
print("hello")
```

- The line starts with `# snakehead:`, is among the first ten lines and comes before the first statement.
  There may be several.
- The words are the command line's long options without the dashes: `name` or `name=value`.
- An unknown word is an error.
- CPython sees only a comment.

`snakehead check --report=options options.py` prints what holds and where it came from:

<!-- from: examples/options.options.txt -->
```
gc=mini                      options.py:2
mode=python                  options.py:1, for that module
pedantic                     options.py:1, for that module
options.py: ok
```

| Words | Count in |
|---|---|
| `mode=`, `pedantic`, `TAG-warnings=...` | the module that has the comment |
| `int=`, `threads=racy` | the main file; an imported module that has one is an error unless the program is built that way |
| `gc=`, `vm`, `standalone`, `target=wasm`, `c-libs=`, `static-cxx`, `separate-methods`, `cxx-modules`, `hash-seed=` | the main file only |

`vm`, `standalone` and `target=wasm` are what [`build`](packaging.md) makes; `run` and `test` do not ask them. `pedantic=off` and `cxx-modules=off` take back what `snakehead.toml` says.

The build profile (`release`, `dev`, `size=`) cannot be written in a file, because one program is built both
ways, and neither can paths or tools (`cc`, `-o`). A file that tries says so:

<!-- from: examples/opt_release.py -->
```python
# snakehead: release
print("hi")
```

<!-- from: examples/opt_release.err -->
```
opt_release.py:1:14: error: release is no option of the source, as the same program is built both ways: give --release on the command line, or write profile = "release" in [build] of snakehead.toml
```

## The language mode

Each module is written in one of two languages, and keeps it wherever it runs: compiled to C++, on the VM, or imported at the REPL's prompt.

- **`mode=snakehead`**: typed Python. What it says in hints holds, and what does not fit is an error when you compile.
- **`mode=python`**: [dynamic code](no-hints.md#dynamic-code), which does what CPython does. Its comments for mypy (`# type: ignore`) are comments.

A module's mode is what the first of these says:

1. `# snakehead: mode=python` (or `mode=snakehead`) at the top of its file;
2. `mode` in an [`[[overrides]]`](#some-modules-alone) of the project file that names it;
3. `mode` in `[build]`, for your own modules;
4. `--mode=python`, for your own modules;
5. nothing: `snakehead`. A package in a `site-packages` or `dist-packages` directory is `python` from step 3 on, as it was written for CPython, and so
   is a module of yours that imports `importlib`. What you type at the REPL's prompt is `python` too, and with it a module that the prompt imports
   itself (`repl --mode=snakehead` checks what is typed as typed code).

The modules of the standard library say their own.

## The project file

`snakehead.toml` stands beside your program, or in a directory above it (`--manifest-path FILE` names another). It is [TOML](https://toml.io):

```toml
[build]
profile = "release"
paths = ["../shared"]

[lints]
pedantic = true
```

- A project with a `pyproject.toml` may write the same tables there, each with `tool.snakehead.` before its name:
  `[tool.snakehead.build]`. Where both files are in one directory, `snakehead.toml` is read and the other's table is not, with a warning.
- The nearest directory's file is the project's; files above it are not read.
- Paths are relative to the file.
- An unknown table or key is an error, with its line.

| Table | Says |
|---|---|
| `[build]` | what the program is built as, and what its code means |
| `[profile.NAME]` | [how a build is optimised](#profiles) |
| `[bin.NAME]` | a program of the project, by a name |
| `[lints]` | the levels of the [warnings](#warnings) |
| `[[overrides]]` | what holds for some modules alone |
| `[run]` | `native = true`: `snakehead run` compiles to C++, as with `--native` |
| `[test]` | `each-file = true`: a process for each test file; `continue-on-collection-errors = true` |
| `[application]` | what a packed program says of itself: [Packaging](packaging.md) |
| `[host]`, `[exports]`, `[load]` | the C++ of a host, and what it and loaded modules may reach: [Hosts](hosts.md), [Libraries](libraries.md) |
| `[ffi]` | C libraries: [Calling C](ffi.md) |
| `[vm]` | the register VM's own options, and `path`, the `shvm` to use: [Building](build.md) |

### [build]

Some keys are options of the command line too, for what changes from one build to the next. The others are written here,
or in the [comment at a file's top](#in-the-source), or given [for once](#for-once) with `--config`.

| In `[build]` | Is |
|---|---|
| `profile = "release"` | `--profile release`, or `--release` |
| `mode = "python"` | `--mode=python`, but it wins over that |
| `int = 64`, `32` or `"native"` | [the size of `int`](#options-that-change-results) |
| `threads = "racy"` | [no locks](#options-that-change-results) |
| `gc = "mini"`, `"incremental"` | [the collector](memory.md) |
| `vm = true`, `standalone = true`, `target = "wasm"`, `pack = "appimage"` | the options of the same names, of `build` |
| `static-cxx = true` | the C++ library is linked into the program |
| `c-libs = "system"`, `"static"`, `"source"` | where the C libraries of standard modules come from; `"auto"`: the system's, else from source |
| `cxx-modules = true` | C++20 modules, not headers and sources |
| `hash-seed = 0` | [the seed of the hashes](#the-seed-of-the-hashes) |
| `fma = true` | [`x * y + z` rounded once](#options-that-change-results) |
| `interrupt-checks = false` | under a [host](hosts.md), for what is shipped: a running script cannot be interrupted |
| `paths = [...]` | more directories to find your modules in (the variable `SNAKEHEADPATH` adds some too) |
| `files = true` or `false` | whether the program has files, where it has a [host](hosts.md) |

### Profiles

A profile says how a program is optimised, not what it does. `dev` is the default of `build` and `run --native`, `release` is for what is
shipped, and `test` is what `test --native` uses. Write `[profile.NAME]` to change one, or to have another:

```toml
[profile.release]
cpu = "x86-64-v3"

[profile.tiny]
inherits = "release"
opt-level = "s"
debug = "none"
```

`snakehead build --profile tiny app.py` uses it, and `profile = "tiny"` in `[build]` or in a `[bin.NAME]` makes it that program's default.

| Key | Values | In `dev` | In `release` |
|---|---|---|---|
| `opt-level` | `0`: quick to compile; `3`: for speed; `"s"`: for size | `0` | `3` |
| `debug` | `"full"`, `"lines"`: the lines alone (what a large release build has unless told otherwise), or `"none"`: no debug information | `"full"` | `"full"` |
| `debug-checks` | `true`, `false`: the runtime's own checks | `true` | `false` |
| `cpu` | a processor whose instructions may all be used (`"x86-64-v3"`, `"native"`) | | any of the target's |
| `separate-methods` | `true`: a release without link-time optimisation compiles each method once | | `false` |

- What a profile does not say is as in the one that it inherits. `test` inherits `release` unless you write another.
- `emit cpp`, which has no profile of its own, writes the code of a small program when `[profile.release]` has `opt-level = "s"`.
- `check --report=options` prints the profile and what it has otherwise than `dev` or `release`.

### For once

```bash
snakehead run --config build.int=64 app.py
snakehead build --release --config 'profile.release.debug="none"' app.py
snakehead check --config 'lints.untyped="warn"' --config 'build.gc="mini"' app.py
```

`--config KEY=VALUE` sets one key, written as in the file: a string has its quotes, so the shell needs another pair around all of it. It
wins over the project file, `[bin.NAME]` and the comments in the source. It cannot name a program (`[bin.NAME]`).

### Several programs

```toml
[build]
gc = "mini"

[bin.game]
path = "src/game.py"
profile = "release"

[bin.editor]
path = "src/editor.py"
int = 64
```

`snakehead run --bin game` is `snakehead run src/game.py`. A `[bin.NAME]` takes the keys of `[build]` too, and they win over
`[build]`'s, whether the program is named by `--bin` or by its file.

### Some modules alone

```toml
[[overrides]]
module = ["legacy.*", "vendor.old"]
mode = "python"
lints = { cpython-diff = "off" }
```

- `legacy.*` is `legacy` and every module below it; a name without `.*` is that module.
- Write `[[overrides]]` once for each group. The last that names a module holds, for each key.
- `mode = "snakehead"` takes modules out of `mode = "python"` in `[build]`.
- A comment in the module wins over it.
- The levels in `lints` count for the program's own modules, not for installed packages.

## Warnings

A warning ends with its tag, in brackets.

| Tag | It says | Default | With `--pedantic` |
|---|---|---|---|
| `cpython-diff` | the result differs from CPython's | warn | warn |
| `cpython-may-diff` | it may differ, depending on the run | warn | warn |
| `always-raises` | this code raises whenever it runs | warn | error |
| `never-called` | a function without hints that nothing calls is not compiled | warn | warn |
| `unused-ignore` | a `# snakehead: ignore[...]` that silences nothing | off | error |
| `untyped` | a name of dynamic code for which no type was found | off | error |
| `unchecked-any` | an `Any` used before its type is tested | off | error |

`TAG = "error"`, `"warn"` or `"off"` in `[lints]` of the project file sets one, whatever `--pedantic` says; for once
`--config 'lints.TAG="off"'`.

Silence one line with `# snakehead: ignore[TAG]`:

<!-- from: examples/ignore.py -->
```python
def show(ratio: float) -> None:
    print(ratio)


show(2)  # snakehead: ignore[cpython-diff]
show(3)
```

Only the second call is reported:

<!-- from: examples/ignore.warn -->
```
ignore.py:6:6: warning: differs from CPython: an int where a float is expected is converted to a float, which prints as one (2.0 where CPython keeps the int and prints 2) [cpython-diff]
  hint: write 3.0 (a float literal)
```

## --pedantic

`--pedantic` makes code that is likely broken an error: the tags marked "error" above.

<!-- from: examples/pedantic.py -->
```python
# snakehead: pedantic


def half(n: int) -> int:
    return n // 0


print(half(1))
```

<!-- from: examples/pedantic.err -->
```
pedantic.py:5:12: error: always raises: the divisor is zero: ZeroDivisionError when it runs, as in CPython [always-raises]
  hint: divide by a value that is not zero
```

It does not look for unused variables or unreachable code: use a linter for those.

## Options that change results

These are keys of `[build]`, and words of the comment at a file's top.

- `int = 64` and `int = 32` (`int = "native"`: the target's size) make `int` a fixed number of bits that wraps.
  Faster, and no longer Python's `int`. The register VM does not have it.
- `threads = "racy"` removes the locks from a program that uses `threading`. A data race can then corrupt
  memory.
- `fma = true` is for speed, and is off unless you write it: the results then differ from CPython's in the last digits. The C++ compiler may
  compute `x * y + z` of floats, written in one expression, with one rounding, by the processor's instruction for it, where CPython rounds
  twice, on every processor. What you get depends on the processor and the C++ compiler too. For one build: `--config build.fma=true`.
  - It counts for your own modules with type hints, compiled by clang or MSVC. Arm64 has the instruction; on x86-64 write
    `cpu = "x86-64-v3"` in a profile as well.
  - It changes nothing in the standard modules, in dynamic code, on the register VM (with its JIT) and on WebAssembly, which round as
    CPython does. With GCC it is an error.
  - `math.fma(x, y, z)` rounds once everywhere, without it.

## The seed of the hashes

The order of a set of strs, and `hash()` of a str or a bytes, change from run to run, as CPython's do: each
process draws a secret, so that nobody who sends a program its keys can choose thousands with one hash. A dict
keeps the order of insertion. For runs that are the same:

- `SNAKEHEAD_HASH_SEED=N` in the environment, 0 to 4294967295, gives what CPython gives under
  `PYTHONHASHSEED=N`. `random`, an empty value or none draws a secret. Another value ends the program at its first
  such hash, with CPython's message. The register VM reads it too.
- `hash-seed = N` in `[build]` makes the seed a constant of a program compiled to C++, which then does not read the
  variable: for a replay or a lockstep simulation. Anyone who has the program can then prepare such keys.
- A build for a microcontroller or WebAssembly has the seed 0, unless the option says another.
