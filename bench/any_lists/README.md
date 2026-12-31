# Lists of `Any` that hold one kind

What [docs/design/any-lists.md](../../docs/design/any-lists.md) measured. Each program prints nanoseconds an item, the fastest of five.

- `kernels.py`: loops and built-ins over `list[Any]` and `dict[str, Any]`; `typed.py`: the same with the types written.
  `snakehead build kernels.py --release -o DIR`, or `snakehead build --vm kernels.py -o k.shbc` and `build/vm/shvm k.shbc`.
- `near.py`: lists of one kind but for one item.
- `random_loops.py SEED COUNT`: a program of random loops, to compare with CPython 3.14.
- `designs.inc`: the three designs by hand, in C++ on the runtime's lists: included in a program's generated C++, its `designs::run()` called.
- `kinds.patch`: a list that keeps the set of its items' kinds (`patch -p0`); `designs_kinds.inc` measures it; `churn.py` changes lists at random.
- `loading/`: a module that is loaded. `snakehead build --lib --vm plug.py -o plug.shbc`, `snakehead build --vm app.py`, then `shvm app.shbc . plug`, the VM built with `--loading`.
