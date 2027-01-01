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
5. From 0.5 the same run then drafts a release on GitHub, with the files below. Look at it and publish it: nothing else does. Those
   for macOS are made by hand, before or after: start `ci.yml` on the tag with the job `dist-macos`, and then run the job `Draft release` again.

## The files

A release from 0.5 has these files, and `SHA256SUMS` of them all:

| System | Files |
|---|---|
| Linux, x86-64 and arm64 | `snakehead-0.5.0-linux-x86_64.tar.gz`, `snakehead_0.5.0_amd64.deb`, `snakehead-0.5.0-x86_64.AppImage`; and `linux-arm64`, `arm64`, `aarch64` |
| macOS on Apple silicon | `snakehead-0.5.0-macos-arm64.tar.gz`, `snakehead-0.5.0-macos-arm64.app.zip` |
| Windows, x86-64 | `snakehead-0.5.0-windows-x86_64.zip` |

Each works where it is put, and nothing is written there. In all of them:

| | |
|---|---|
| `bin/snakehead` | the compiler, with the register VM in the same executable: so `run`, `test`, `repl` and `build --vm --standalone` need no C++ compiler and no Python. On x86-64 Linux that VM has MIR's JIT too ([mir-vm.md](design/mir-vm.md)), which is off unless `SNAKEHEAD_VM_MIR=1000` is set; `lib/shvm` has it not |
| `lib/shvm` | the VM alone, small, which `build --vm --standalone` puts a program into |
| `runtime/`, `stdlib/`, `cpython-compat/` | as in the repository, without the runtime's tests, its benchmarks and the boards' firmware (`runtime/mcu`) |
| `lib/standard.shbc` | the standard modules compiled for modules loaded while a program runs, which would take a minute or two at the first use |
| `lib/library-checked/`, `lib/library-cpp/` | what the compiler made of the standard modules when it checked them, and their C++ for development builds, made beforehand ([build.md](build.md#the-build-cache)) |
| `LICENSE`, `THIRD-PARTY-NOTICES.txt` | the notices of the runtime and the standard modules (CPython, Unicode and others), of HACL* in `shvm`, and of what is in the compiler: OCaml's library, after which the translated one's is written, and on Windows OCaml's runtime, MinGW-w64 and FlexDLL. `runtime/` and `stdlib/` have their `LICENSE-CPYTHON` |
| `README.md` | how to install it, and what that system needs |
| `snakehead-release.txt` | the version, the system, the commit. By this file the compiler knows that it is a release: it takes `lib/shvm`, and builds any other VM in the user's cache |

- **`.deb`**: in `/usr/lib/snakehead`, with links in `/usr/bin`. It depends on glibc alone and recommends clang and lld, which apt installs too unless it is
  given `--no-install-recommends`: programs run on the VM without them.
- **`.AppImage`**: mounted read-only, and at another place at each start. As what a build keeps of the runtime's headers is found by their place, the first start copies the
  release into the user's cache (120 MB, `~/.cache/snakehead/appimage`) and runs it from there; without a cache it runs from the mount, and each run compiles the runtime again.
- **`.app`**: opened, it starts a Terminal in which `snakehead` is on the PATH, and prints the line that puts it on the PATH of every one. The files are in `Contents/Resources/snakehead`.

**What a user needs** is a C++20 compiler, for what is compiled to C++: clang++ or GCC 13 on Linux, Xcode's command line tools on macOS, and on
Windows Visual Studio 2022's C++ tools, with or without clang. On Linux the executables need the glibc that `GLIBC` in `tools/dist.py` names, which is
Ubuntu 24.04's; the script fails where one asks for a later.

```bash
python tools/dist.py --build                # build/dist: all that this machine's system has (--format archive, deb, appimage, app)
python tests/dist_test.py                   # tries each, put elsewhere, first with an empty PATH
```

- **Which compiler is in it**: `FRONTS` in `tools/dist.py`, one entry for each that can be packed, with how it is built, where its executable is
  and whose licences that has; `RELEASED` names those that a release has on each system. The rest asks of a compiler only that it is one executable,
  answers `--version`, and finds `runtime/` and `stdlib/` upward from itself.
- **The compiler of a release is the self-hosted one** (`self-host`; [design/self-hosting-front.md](design/self-hosting-front.md)): translated from the OCaml and compiled by Snakehead. A tag asks that
  every test has passed with it: `CI-Jobs: release` has them run by it, not by the OCaml one that development uses.
- **The CI makes them** in the jobs `dist-linux`, `dist-arm64` and `dist-windows`, which are of the week's set and so of a release's run: a commit
  whose files do not work gets no tag. `.github/ci/release.sh` takes what these jobs left, by the tagged commit, and builds nothing
  again: what is published is what was tried. It is kept for 30 days. `dist-macos` is in no set, as `macos` is not.
- `bash .github/ci/release.sh --dry-run` fetches and checks the files, and says what it would draft.

**Decided for 0.5** (2026-12-31):

- The compiler in the files is the self-hosted one on every system, Windows too, compiled to C++, with the VM in the same executable (2027-01-01). There is none that is bytecode itself. The OCaml one is for development, and no release has it. A user's own program
  is still built to bytecode with the VM by `build --vm --standalone`.
- The `.app` is given in a zip, not a disk image.
- Nothing is signed with a certificate, for macOS or for Windows.
- Linux: glibc 2.38 or later, the system that the CI tests on. Ubuntu 22.04, Debian 12 and RHEL 9 are older. macOS: 15 or later.
- A person looks at the draft and publishes it.
- The icon (`tools/release/icon.svg`, in the AppImage) is a provisional one; the `.app` has none.

**Signing.** Without a certificate the files for macOS are signed ad hoc, which arm64 needs to start them, and those for Windows are not signed: both systems warn of
what a browser downloaded, and `README.md` says what to do. With a Developer ID (Apple's developer programme) in the keychain of a Mac:

```bash
SNAKEHEAD_CODESIGN_IDENTITY="Developer ID Application: NAME (TEAM)" python tools/dist.py --format app
xcrun notarytool submit build/dist/snakehead-0.5.0-macos-arm64.app.zip --keychain-profile PROFILE --wait
```

Then unpack it, `xcrun stapler staple Snakehead.app`, and pack it again with `ditto -c -k --keepParent`; its `.sha256` is to be made again. The files signed ad hoc are tried on a Mac by `dist-macos`, all but what the Finder and a Terminal do with the `.app`; a certificate and a notarization have not been tried.
