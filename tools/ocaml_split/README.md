<!-- SPDX-License-Identifier: MIT -->
# Taking a large module of the compiler apart

`split.py` writes the files that a module of `compiler/ocaml/src` is taken apart into, by a plan (`NAME.plan`). The text of the definitions stays as it is, so the change can be made again. Where another branch has
changed the module, no conflict is resolved by hand:

1. Merge, and take the other branch's whole module: `git checkout --theirs compiler/ocaml/src/semantic/check.ml`.
2. `dune build`, for the module's typed tree, from which the script reads what uses what.
3. `python tools/ocaml_split/split.py tools/ocaml_split/check.plan`, and `dune build` again.

A definition that the plan does not name goes to the file that `rest` names. Where that is too late (an earlier file uses it) the script says so: name it
in the plan. A name of the plan that is gone is an error too.

| In a plan | What |
|---|---|
| `source FILE` | the module |
| `file NAME`, lines, `--`, names | a file, its text until the first definition (`(* opens *)` stands for the files it uses), and the definitions in it. Each file uses only those before it |
| `` `type t = ..` `` | among the names: a definition without one, by the 60 first characters of its text |
| `rest NAME` | the file of all that is not named |
| `facade` | the file of the rest includes the others, so that the module has all that it had: for one that many files use by its name |
| `forward NAMES` | functions called through a reference that a header defines: no file waits for theirs |
| `gone NAMES` | definitions that are not written: the headers have them |
| `drop COMMENT` | a comment that is not written: a section's title that the file's own says |
| `edit NAME`, lines, `==`, lines, `--` | a text in the definition and what stands in its place |

A `let rec ... and ...` becomes as many definitions as its calls make: each comes after what it uses, and only those that
call one another stay together. `uses.ml` reads that from the `.cmt`.

After it, run `python tools/self_host.py --check`, not only `--translate`. A type that OCaml infers of a whole module may come out
narrower of its parts (a polymorphic variant's tags, each written in another file), which OCaml takes and Snakehead refuses in the
translated compiler: write the type at the parameter.

These files go once no branch is left that has the module whole.
