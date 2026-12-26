# Releases

Part of the compiler's documentation: the index is `COMPILER.md`.

## Numbers and tags

A release is `0.MINOR.PATCH`, and its tag the same three numbers (`0.2.0`, `0.2.1`), annotated, with
the list of what changed as its message. The two-number names are the branches (`0.2`, `0.3`); the
first release's tag, `0.1`, is from before this rule. A tag is never moved: a mistake is the next
number. `snakehead --version` and `snakehead.opam` name the release; on a branch between two
releases they name the next one with `-dev` (`0.2.1-dev`).

- A **minor** release has the new features, and may change anything: there is no compatibility
  promise yet (README.md).
- A **patch** release has fixes only: a wrong result, a crash, a program the specification accepts
  that does not compile, a build that fails with a toolchain; and tests and documents. No new
  feature, no new version of the VM's images or of the HIR's JSON. A program that the release before
  it compiles is refused only where it gave a silently wrong result.

## Branches

- `0.N` is a minor release's branch: development until `0.N.0`, fixes from then on.
- A fix goes into the oldest branch that is maintained and has the fault, and that branch is merged
  into the next one (`0.2` into `0.3`), so that no fix is forgotten. Features go into the newest
  branch only.
- `main` is the latest release: it only ever moves forward to a tagged commit.
- With `0.3.0` out, `0.2` gets no more releases, unless a fault is grave.
- `0.4` is where development goes on; `0.3` gets fixes only.

## When

- A fault that corrupts a value or memory: a patch release as soon as it is fixed. Other fixes are
  gathered, so that all the CI's jobs run once for several.
- A tag is put on a commit on which every CI job passed (docs/internals.md, "The CI"): its check `Release result`, which a
  run of `CI-Jobs: release` or `CI-Jobs: full` ends in, and a push's few jobs do not. Nothing runs on a push to `main`,
  whose commit has passed on its branch. (GitHub starts the nights from there: docs/internals.md, "The CI")

## Steps

1. `number` in `compiler/ocaml/src/cli/version.ml` and `snakehead.opam`: the release's number, without `-dev`; `CI-Jobs: release` on a line of the
   commit's message.
2. Push the branch; wait for its CI to pass.
3. Fast-forward `main` to that commit.
4. The next commit on the branch sets the next number with `-dev` and adds `docs/releases/0.2.1.md`:
   `Commit: ` and the released commit's 40 digits, an empty line, then the tag's message, the list of
   what changed. Pushed, it has `.github/workflows/tag.yml` put the tag, once it has checked that the
   commit is on the release's branch, names that version and has a green `Release result`. Merge the
   branch into the next one, which keeps its own number.
