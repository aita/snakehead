# The CI in tiers

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: decided, 2026-12-26**; how far it is built is in "The steps". Times are machine minutes of 0.3's last green full run (88 jobs,
913 minutes, 87 of waiting) and of 90 runs since 23 December; *est.* marks what is computed or guessed. 0.4 has no green
full run yet. GitHub runs 20 of our jobs at once, so 913 minutes take 46 at the least; three days ago the full set was 160.

## The tiers

| | when | what | machine (*est.*) | waiting (*est.*) |
|---|---|---|---|---|
| **push** | a push to `0.3`, `0.4` without `[skip ci]` | below | up to 142 (measured) | 12 to 15 (measured) |
| **night** | `0.4` has moved | on its tip: about 300 minutes that fail often or are cheap, and a third of the other 500; what has passed for the same inputs is carried | 480 at most, 631 measured before (below) | 45, of nobody |
| **week** | Sunday's night (with a run of its own for macOS, the job `macos`, for whose machine nothing else waits); before a `0.N.0` | everything, nothing carried over | 866 | 60 |
| **release** | asked for, on the commit to be tagged | what has not passed for the same inputs | 20 if only the version changed, 310 if the runtime did not, else 866 | 11, 40, 60 |

**push** is both compilers (5; 12 today), `front-end`, `runtime-clang`, `build-clang`, `docs`, `re`, `ffi-linux`, `expect-clang`,
`vm-corpus` (30), `formal` on two machines (11), `loading` with less fuzzing (6), and of the corpus:

- on clang, the programs whose generated C++ changed or, for a change of the runtime, the nearest by `affected_names.py`, for 8 minutes;
- on **every** toolchain, the programs whose own files changed;
- a seventh of all, another one each push, on three machines (18): MSVC (its two forms in turn), WebAssembly (at times GCC), and
  clang with `--all-threads --stress`.

The compiler's job must shrink from 3-7 minutes to 2: most of it is opam and the system's packages it asks for, so the whole switch is kept. (`dune test`
takes 4 seconds, `snakehead-formal` 14: a job of their own would save nothing.)

**night** has `front-end-slow`, `selfhost`, `corpus-wasm` and the small jobs every time; `corpus-msvc`, its module form, `threads-*`,
`corpus-gcc` and the clang variants in three turns. So each job runs within three nights on which `0.4` moved, but for those of the week.

**What a night costs.** The first one (`night-1`, 2026-12-26) took 631 minutes and 62 of waiting, and `front-end-slow` was stopped at its limit of 60. Of these
40 were `relations_test` on Windows, which had no way to stop a random program that runs away. Since then:

- a night carries results as a push does (the week's run carries nothing, and finds what a carried result hid);
- `corpus-msvc-modules` (64) runs in one turn of three, not each night: what it found that night the others found too, but for one program,
  and each push has a part of it;
- `--assert-wrapping`, `-X no-opt` and `--one-thread` (28, 22 and 11) run in the week's set alone: "The clang variants";
- `boards` (3) too: programs built for the microcontroller boards change seldom, but in no set nobody saw that the smallest had grown by a third;
- `self-host` too: it needs the self-hosted compiler, which takes an hour to build;
- `dist-linux`, `dist-arm64` and `dist-windows` too: they make and try a release's files, which are asked for at a release, and what they are made of
  the other jobs test each night;
- `front-end-slow` is divided between two machines, and `tests/cpython_lib_test.py`, which takes every processor, has one of its own (`cpython-lib`).

That makes 460 to 480 a turn (*est.*) where the runtime moved, and less where it did not. Still long: `large_frames` in MSVC's release build, 20 minutes for one
program, whose large frames are what it tests.

**What a push costs, measured** (2026-12-26, on 0.4):

| what changed | machine | waiting |
|---|---|---|
| the runtime, the driver, or anything every program sees: all of the set runs | 118 to 142 | 14 to 15, and as long as other runs hold the 20 machines |
| nothing since a run, but what no job sees: 12 of 22 jobs were carried; what had failed, the job that fetches and the samples ran | 70 | 12 |
| the compiler, where most programs' C++ stays the same | about 90 *est.*: `corpus-clang` runs the programs whose C++ changed | 12 *est.* |

The first run took 139 and 29: every job waited for Windows' compiler, and `loading`, `build-clang` and `formal-corpus` took 15 each. Now Linux does not wait for
Windows, those jobs are divided or, of `loading`, left to the night but for a part, and `corpus-clang` has four machines. The aim is 15 minutes of waiting
where the runtime did not change; what does not fit goes to the night. The machine's minutes are free, and come second.

## Where the time goes, measured on 2027-01-01

A full run of 0.5 (run 53121397180, 118 jobs, 42 of them failed): 1,905 machine minutes, 141 of waiting, 69 of the machines' minutes outside the jobs' own
commands. 13.5 machines ran on average, of 20; a full run of 0.3 was queued beside it for two hours. `threads-msvc` began at minute 103 and ended the run.

What a developer waits for, and each job of the CI at its beginning, is what the cache has to make again. 40 programs of `corpus_test` in 4 parts on
4 processors, one run each, seconds of waiting (and of the processors):

| after | before | now | now, with `claude/05-build-time` |
|---|---|---|---|
| no change | 14 (45) | 15 (50) | |
| a line of a runtime header | 62 (240) | 32 (113) | |
| a line of the compiler that changes no C++ | 134 (382) | 95 (208) | 47 (122) |
| nothing in the cache | 128 (365) | | 60 (198) |

- **The runtime's objects, its precompiled header and the library's objects** had the compiler's digest, the files' times and the time of their own
  compile in their keys. They are kept by contents now, and of several builds that miss them one makes them ([build.md](../build.md)).
- **The library's C++** (`Library_files`) is made again by each new compiler, 168 seconds of a processor for its four kinds. The compiler's job makes it once for a
  run's other jobs of that system, in 51 seconds on Linux. With both, run 53145610354: `corpus-clang`'s six parts 37 minutes, not 56, `runtime-gcc` 11.5, not 14,
  `build-clang 1/2` 5.9, not 9.1; the compiler's own job 2.0, not 1.4.
- **The longest jobs start first** in every set (`MINUTES` in `ci.py`).
- `corpus_test` without `--shard` runs as many parts as there are processors, and `affected.py` uses all of them and compares with the nearest branch of development.

## What is found later

16 of the 21 failed full runs of `0.3`, `0.4` and `main` had a failure in a job of the push tier. Programs that failed on another toolchain or variant
and not on plain clang make 39 pairs of run and toolchain. In 29 of them a program whose own files had changed was among those that
failed; the seventh makes that 32 or 33 (*est.*). The rest is found one to three nights later. Such faults were `lentlists` (on clang,
only with `--all-threads`), `vm_dynamic_cache_keys` (only with the store entry), `std_compressed_files` on MSVC, `os_pread` on
WebAssembly, `threads_dynamic_fields` (GCC's ThreadSanitizer), the figures of `speed`, and the compiler's ports in Python (`selfhost`).

## Results that carry over

A job's **key** is a digest of its commands, the tools' versions and the whole tree less what a list says it cannot see: a new file is
in every key. The version's number moves to a file of its own, in the keys of the jobs that print it. The corpus jobs have a key **for each
program**: its files, the C++ generated for it with the job's options, the runtime, the driver, the test's code, the tools. Between the last
two candidates for 0.3.1 no file of the runtime changed, and the C++ of 46 of 2,276 golden names; all 913 minutes ran again.

A job that passes uploads an artifact `passed-<job>-<key>` (the commit, the run, the runner's image, the programs' keys), one that
fails `failed-<job>-<key>`, kept 14 days. One request finds an artifact by name, in every run and branch; a cache is not seen from other
branches, and a status belongs to one commit. A carried result can be wrong, by:

- **an input no key has**: the weekly run carries nothing, and says so where a job fails whose key had passed;
- **a new image of the runner**: a result of another image is not carried;
- **luck**: a key that has both passed and failed is *flaky*, named so, and not carried until the job passes 20 times (`x20`);
- **the network**: a job that fetches (`native_test --fetch`, the outside suites) is never carried.

**The release rule** stays: the commit to be tagged has passed the full set, each job on this commit or on one with the same key. The release run
ends in a check of its own, `Release result`, with a line for each job: ran here, or the run it is carried from. `tag.sh` asks for that check
(today's `CI result` would be green after a push tier too), and `ci.py verify COMMIT` computes and looks up the keys again anywhere.

## The clang variants

`-X assert-ranges`, `--assert-wrapping`, `-X no-opt`, `--poison-freed`, `--one-thread` and `--share-at-call`, in 17 to 79 runs each, **never** found
a program that no other corpus job found. `--store-entry` did in 5 runs, `--stress` in 2, `cxx-modules = true` in 2, `--all-threads` in 1; GCC in 1.

- `--poison-freed` was `corpus-clang` run again: the dev profile's debug checks fill freed cells already, and the runtime's preprocessed text is the same
  byte for byte. It goes. `-X assert-ranges --store-entry` become one build, `corpus-clang-checks`: 55 minutes to about 22 (*est.*).
  `tests/planted_test.py` plants a fault of each kind in a copy of the runtime, and each is found with all the checks on.
- The three with `--stress` stay apart, as they collect or publish at different places. `--assert-wrapping`, `-X no-opt` and `--one-thread` run in the week's set
  and for a release.

## The slowest jobs

- **`threads-msvc`** (87; one machine 48). `corpus-msvc` runs its dev half already, with the same options: 14 minutes less. In the release
  half every link generates the whole runtime's code again (`/GL`, `/LTCG`): about 100 seconds a program. One part of twelve takes
  43 minutes, the others 11 to 17: it has `large_frames`, 200 lines of long sums (the likely cause, not measured alone). It starts first, on a
  processor of its own.
- **`corpus-msvc-release`**: all programs as `cl /O2` compiles them, on six machines. Without `/GL` (`_CL_=/GL-`), which would take some 100 seconds a
  program. 0.4.2's `int.to_bytes()` was wrong in MSVC's release builds alone, and no job ran them but `threads-msvc`.
- **`corpus-msvc`** (72): 11 seconds a program, 6.4 in the module form, 3.8 with clang, for which the driver precompiles the runtime's headers and
  caches its objects; it does neither for MSVC. With a precompiled header about 45 (*est.*): a change of the compiler, so a step of its own.
- **Several programs in one executable**: no. It saves links only, and each program's start, exit and report are what is compared.
- **Parts** are dealt out by the last run's times, not every N-th program, so that they end together.

## Failing early

The release run is the push tier and, if that is green, the rest: 16 of the 21 failed runs would have ended after 11 minutes. A green one
takes those 11 longer. The night runs everything it has and gives all faults at once. The last job of each tier writes one report: each failed
program once, with the jobs it fails in and whether its files changed. Nothing is run again by itself.

## What one types

On a branch `python tests/affected.py --run`, as now; for the CI there `CI-Jobs: push`, or names (`CI-Jobs: corpus-msvc threads-* x20`).
On `0.3` and `0.4` nothing, or `[skip ci]`. For a release `CI-Jobs: release` in the version's commit. `CI-Jobs: full` is everything, nothing carried.

## The steps

1. **Built.** The sets, the compiler's job, `Release result` and `tag.sh`, the report, the night's starter. A push no longer runs the full set.
2. **Built.** Changed programs on every toolchain, the seventh, parts by time, `threads-msvc` without its dev half.
3. **Built.** Keys for jobs, then for programs; `verify`; the weekly run. (On a push `corpus-clang` leaves out the programs whose key has passed: after a change
   of the runtime it runs whole, 24 minutes on three machines, not the nearest programs for 8.)
4. **Built.** The checks in one build; the precompiled header for MSVC.

**Decided too**: GitHub schedules only the default branch's workflow, and `main` moves only at a release. The night needs a small workflow there that
starts `ci.yml` on `0.4`: it comes with the next 0.3 patch. Until then the night is started by hand.
