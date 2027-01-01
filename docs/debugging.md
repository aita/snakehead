# Debugging

## Tracebacks

An exception that nothing catches prints a traceback and ends the program with status 1, in every profile,
`--release` too:

<!-- from: examples/traceback_demo.trace -->
```
Traceback (most recent call last):
  File "traceback_demo.py", line 11, in <module>
    main()
  File "traceback_demo.py", line 8, in main
    print(price(prices, "coffee"))
  File "traceback_demo.py", line 2, in price
    return prices[name]
KeyError: 'coffee'
```

(The program is in the [tutorial](tutorial.md#3-when-it-goes-wrong).) It differs from CPython's in the
following:

- There are no `^^^^` lines under the source line.
- A file is named as it was built, and a statement of several lines shows its first.
- Frames of library code are left out.
- A program that is shipped without its `.snkmap` file beside it prints the frames without their source
  lines. So does one with the `.snkmap` of another build, or a damaged one, beside it.
- On the register VM a program that ends in `if __name__ == "__main__": main()` has no `<module>` frame
  above `main`.

`traceback.print_exc()`, `format_exc()` and the like give the same text inside the program
([Standard modules](stdlib.md)).

## Print and log

`print()` works as usual, and `print(x, file=sys.stderr)` keeps diagnostics apart from output. Both
`logging` and Snakehead's own `snakehead.log` are supported ([Standard modules](stdlib.md)).

## Finding a fault

1. Run the program under CPython. A program Snakehead accepts is a Python program, so your usual debugger
   works on it. If CPython does the same, the fault is in the program.
2. If the results differ, look for a `[cpython-diff]` warning in `snakehead check`, and at
   [Differences from CPython](differences.md). A difference that is in neither is a bug in Snakehead.
3. Recursion that goes too deep raises `RecursionError`, but not always at CPython's depth.

## Fatal errors

A few faults cannot be caught with `except`: the memory runs out, the native stack runs out, a C++ host
breaks its rules, or a value appears that compiled code cannot hold. The program prints `Fatal error: ` and
the kind, then the frames, and exits with status 1. No `finally` runs.

Its line numbers come from the debug information, which builds have by default. `debug = "none"` in `[profile.NAME]` leaves it out
and makes a smaller program; a fatal error may then lack the Python line. `debug = "lines"` keeps the lines and
leaves out what only a C++ debugger reads, the types and variables. A release build is made so (not on Windows)
unless `debug = "full"` is given.

## C++ debuggers

gdb, lldb and Visual Studio debug the generated C++, not your Python: there are no breakpoints on `.py`
lines. `snakehead emit cpp program.py -o out` writes the C++ to read. Views that show an `int`'s value are in
`runtime/debug/`:

```
source runtime/debug/snakehead_gdb.py                  (gdb)
command script import runtime/debug/snakehead_lldb.py  (lldb)
```

and `runtime/debug/snakehead.natvis` for Visual Studio.

## More checks

The `dev` profile has the runtime's debug checks. They find mistakes in C++ host code, not in a Python
program. `--release --config profile.release.debug-checks=true` has them in an optimised build.

## WebAssembly

A fatal error's report from a build that runs outside `snakehead run` shows offsets. Turn them into lines
with:

```bash
node build/wasm-dev/app.js 2>&1 | snakehead symbolize build/wasm-dev/app.js
```

## A build that is slow or odd

`-v` prints what is compiled again and why the rest is not; `--timings` prints the seconds of each
stage.
