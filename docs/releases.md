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
5. From 0.5 the same run then drafts a release on GitHub, with the archives below. Look at it and publish it: nothing else does. The
   archive for macOS is made by hand, before or after: start `ci.yml` on the tag with the job `dist-macos`, and then run the job `Draft release` again.

## The archives

A release from 0.5 has an archive for each system, `snakehead-0.5.0-linux-x86_64.tar.gz`, `-linux-arm64.tar.gz`, `-macos-arm64.tar.gz` and
`-windows-x86_64.zip`, and `SHA256SUMS`. An archive works where it is unpacked, and nothing is written there.

| In it | |
|---|---|
| `bin/snakehead`, `bin/shvm` | the compiler and the register VM. With the VM there, `vm --run`, `repl`, `test` and `--kind=bundle` need no C++ compiler and no Python |
| `runtime/`, `stdlib/`, `cpython-compat/` | as in the repository, without the runtime's tests, its benchmarks and the boards' firmware (`runtime/mcu`) |
| `lib/standard.shbc` | the standard modules compiled for modules loaded while a program runs, which would take a minute or two at the first use |
| `LICENSE`, `THIRD-PARTY-NOTICES.txt` | the notices of the runtime and the standard modules (CPython, Unicode and others), of HACL* in `shvm`, and of what is linked into the compiler: OCaml and Yojson, and on Windows MinGW-w64 and FlexDLL. `runtime/` and `stdlib/` have their `LICENSE-CPYTHON` |
| `README.md` | how to install it, and what that system needs |
| `snakehead-release.txt` | the version, the system, the commit. By this file the compiler knows that it is a release: it takes `bin/shvm`, and builds any other VM in the user's cache |

**What a user needs** is a C++20 compiler, for `run` and `build`: clang++ or GCC 13 on Linux, Xcode's command line tools on macOS, and on
Windows Visual Studio 2022's C++ tools, with or without clang. The Linux archives need the glibc that `GLIBC` in `tools/dist.py` names, which is
Ubuntu 24.04's; the script fails where an executable asks for a later one.

```bash
python tools/dist.py --build      # build/dist/snakehead-VERSION-SYSTEM.tar.gz, for this machine
python tests/dist_test.py         # tries it, unpacked elsewhere, first with an empty PATH
```

- **Which compiler is in it**: `FRONTS` in `tools/dist.py`, one entry for each that can be packed, with how it is built, where its executable is
  and whose licences that has; `FRONT` names the one that is released. The rest asks of a compiler only that it is one executable,
  answers `--version`, and finds `runtime/` and `stdlib/` upward from itself.
- **The CI makes them** in the jobs `dist-linux`, `dist-arm64` and `dist-windows`, which are of the week's set and so of a release's run: a commit
  whose archive does not work gets no tag. `.github/ci/release.sh` takes the files that these jobs left, by the tagged commit, and builds nothing
  again: what is published is what was tried. They are kept for 30 days. `dist-macos` is in no set, as `macos` is not.
- `bash .github/ci/release.sh --dry-run` fetches and checks the archives, and says what it would draft.
- **They are not signed.** macOS and Windows warn of a program that a browser downloaded; `README.md` in the archive says what to do.
