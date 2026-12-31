# Options

An option can be given on the command line, in a comment at the top of a file, or in the project file
`snakehead.build`. The command line wins over the comment, and the comment over the project file.
[Commands](usage.md) lists the commands.

## In the source

<!-- from: examples/options.py -->
```python
# snakehead: dynamic, pedantic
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
dynamic                      options.py:1, for that module
pedantic                     options.py:1, for that module
options.py: ok
```

| Words | Count in |
|---|---|
| `dynamic`, `pedantic`, `TAG-warnings=...` | the module that has the comment |
| `int=`, `threads=racy` | the main file; an imported module that has one is an error unless the program is built that way |
| `gc=`, `vm`, `standalone`, `target=wasm`, `c-libs=`, `static-cxx`, `separate-methods`, `cxx-modules`, `hash-seed=` | the main file only |

`vm`, `standalone` and `target=wasm` are what [`build`](packaging.md) makes; `run` and `test` do not ask them. `pedantic=off` and `cxx-modules=off` take back what `snakehead.build` says.

The build profile (`release`, `dev`, `size=`) cannot be written in a file, because one program is built both
ways, and neither can paths or tools (`cc`, `-o`). A file that tries says so:

<!-- from: examples/opt_release.py -->
```python
# snakehead: release
print("hi")
```

<!-- from: examples/opt_release.err -->
```
opt_release.py:1:14: error: release is no option of the source, as the same program is built both ways: give --release on the command line, or build(release=True) in snakehead.build
```

## In the project file

`snakehead.build` sits beside your program (or above it; `--project FILE` names another). It takes calls
with literal arguments:

```python
build(release=True, pedantic=True, paths=["../shared"])
```

| In `build(...)` | Same as |
|---|---|
| `release=True` | `--release` |
| `pedantic=True`, `dynamic=True` (or a list of modules) | `--pedantic`, `--dynamic` |
| `open_exports=True` (or a list of modules) | `--open-exports` |
| `int=64`, `threads="racy"`, `gc="mini"` | `--int 64`, `--threads=racy`, `--gc mini` |
| `vm=True`, `standalone=True`, `target="wasm"`, `pack="appimage"` | the options of the same names, of `build` |
| `static_cxx=True`, `separate_methods=True`, `cxx_modules=True`, `c_libs="source"` | the options of the same names, with `-` for `_` |
| `hash_seed=0` | `--hash-seed 0` |
| `paths=[...]` | more directories to find your modules in (the variable `SNAKEHEADPATH` adds some too) |

`run(native=True)` makes `snakehead run` compile this program to C++, as `--native` does. `warnings(cpython_diff="off")` sets the level of one kind of warning. What a host or a C library needs in
this file is in [Hosts](hosts.md) and [Calling C](ffi.md).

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

`--TAG-warnings=error|warn|off` sets one, whatever `--pedantic` says.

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

- `--int 64` and `--int 32` (`--int native`: the target's size) make `int` a fixed number of bits that wraps.
  Faster, and no longer Python's `int`. The register VM does not have it.
- `--threads=racy` removes the locks from a program that uses `threading`. A data race can then corrupt
  memory.

## The seed of the hashes

The order of a set of strs, and `hash()` of a str or a bytes, change from run to run, as CPython's do: each
process draws a secret, so that nobody who sends a program its keys can choose thousands with one hash. A dict
keeps the order of insertion. For runs that are the same:

- `SNAKEHEAD_HASH_SEED=N` in the environment, 0 to 4294967295, gives what CPython gives under
  `PYTHONHASHSEED=N`. `random`, an empty value or none draws a secret. Another value ends the program at its first
  such hash, with CPython's message. The register VM reads it too.
- `--hash-seed N` makes the seed a constant of a program compiled to C++, which then does not read the
  variable: for a replay or a lockstep simulation. Anyone who has the program can then prepare such keys.
- A build for a microcontroller or WebAssembly has the seed 0, unless the option says another.
