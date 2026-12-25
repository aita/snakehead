# The compiler, twice

| Directory | What it is |
|---|---|
| [`ocaml/`](ocaml/) | the compiler you run, written in OCaml, and the reference for the other one |
| [`python/`](python/README.md) | the same compiler in the Python that Snakehead compiles: so far some of its parts, held to the OCaml's output by tests |

The names say what each is written in. Both compile Python.

In `ocaml/`: `src/` has a directory for each part, in the order a program goes through them (`syntax`, `hir`, `semantic`,
`opt`, then `lower` and `cpp` for C++ or `vm` for the register VM), `src/driver/` runs the C++ compilers, and `src/cli/` is the
`snakehead` command. `tests/` is what `dune test` runs. `formal/` is `snakehead-formal`, a tool of the tests that `dune build` leaves out
([formal/README.md](../formal/README.md)).

What each file does: [docs/internals.md](../docs/internals.md).
