# SPDX-License-Identifier: MIT
"""The CI's jobs: what each runs, on what, and in which set (docs/internals.md, "The CI").

    python .github/ci/ci.py list                        # every job, its sets and its commands
    python .github/ci/ci.py run JOB [--shard K/N] [--repeat R] [-j J]   # what the CI runs, here
    python .github/ci/ci.py times RUN                   # tests/corpus_times.txt, from the logs of a run (needs gh)
    python .github/ci/ci.py carry DIR                   # the plan without what has passed for the same files (a release, a push)
    python .github/ci/ci.py verify IMAGE...             # whether every job has passed for HEAD's files, and where ("ubuntu24 20261129.29.1")
    python .github/ci/ci.py sample                      # the programs of the sample-* jobs on this push (build/ci-plan)
    python .github/ci/ci.py report DIR                  # what failed in a run, each once, from its jobs' files
    python .github/ci/ci.py matrix                      # the workflow's matrix, from its event

JOBS is the one list: a new suite, toolchain or option is one more entry of it, and the workflow
(.github/workflows/ci.yml) does not change. A ThreadSanitizer job, say, is

    Job("runtime-clang-tsan", NIGHT, LLVM, [py("tests/runtime_test.py", "--tsan")]),

Which jobs run (docs/internals.md, "The CI"): on a push to a branch of RELEASE_BRANCHES the push set, on one
to another branch none, unless the last commit asks. A run by hand (workflow_dispatch) names a set, or jobs
by a pattern, and how many times to repeat them; so does a line of the last commit's message:

    CI-Jobs: push                                # what a push to 0.4 runs
    CI-Jobs: release                             # the push set and, if it is green, all the others: a commit to be tagged
    CI-Jobs: full                                # all of them at once
    CI-Jobs: corpus-clang-stress runtime-* x20   # by name (on the branches of RELEASE_BRANCHES a set alone)

night-1, night-2 and night-3 are the night set with a third of the jobs of TURN (.github/ci/night.sh takes the next one).
`by-self-host` beside them has the tests run by the compiler of a release (CI-Jobs: release by-self-host).
A repeated job runs its commands that many times on each of its machines, and fails if one run
does; its log says how many did.
"""
from __future__ import annotations

import argparse
import fnmatch
import hashlib
import io
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import threading
import time
import zipfile
from collections import defaultdict
from collections.abc import Iterable
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from functools import cache
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent.parent
sys.path.insert(0, str(ROOT / "tests"))

import shard  # noqa: E402

RELEASE_BRANCHES = ("0.2", "0.3", "0.4", "0.5")   # (main only ever moves to a tagged commit, tested on its branch: docs/releases.md)
PUSH = "push"                    # at once, on every push to a release branch: under about 12 minutes of waiting
SAMPLE = "sample"                # with it: of the other toolchains and variants the programs that changed, and a part in turn
NIGHT = "night"                  # every night on which the branch moved: what often fails, or takes little
TURN = ("night-1", "night-2", "night-3")   # one of these a night, beside NIGHT: about as long as each other
WEEK = "week"                    # with the full set alone, on Sundays, and for a release: what never found a fault that no other job did
BY_HAND = "by hand"              # in no set: runs only where its name is asked for
FULL, RELEASE = "full", "release"          # all but BY_HAND: at once, or PUSH first
# The compiler of a release is the self-hosted one (tools/self_host.py), and the tests' is the OCaml one. BY_SELF_HOST among the words: the tests of
# the run have the one of a release, built first, which takes an hour or more.
# RELEASE_BY_SELF_HOST: so has every `release` and `full`, and nothing else may be tagged (decided 2027-01-01)
BY_SELF_HOST = "by-self-host"
RELEASE_BY_SELF_HOST = True
AT_NIGHT = (10, 5)               # machines a night takes of the 20 that GitHub gives at once: Linux, Windows

LINUX, WINDOWS, ARM, MAC = "ubuntu-24.04", "windows-2022", "ubuntu-24.04-arm", "macos-15"
# (ci.yml's job that builds the compiler on each system, and the one that runs the tests there at once)
SYSTEMS = {LINUX: ("compiler", "test"), WINDOWS: ("compiler-windows", "windows"), ARM: ("compiler-arm", "arm"), MAC: ("compiler-mac", "mac")}


@dataclass(frozen=True)
class Tools:
    """What a job needs installed: the workflow's steps look at these names."""
    os: str
    names: tuple[str, ...]


FRONT = Tools(LINUX, ("llvm", "pip", "cpython-lib"))   # (cpython-lib: the files of CPython's own tests, kept in the CI's cache)
FORMAL = Tools(LINUX, ("llvm", "pip", "formal"))   # snakehead-formal and the test programs in OCaml, which the compiler's job builds
LLVM = Tools(LINUX, ("llvm",))                      # clang 18, lld, llvm-symbolizer
DEBUG = Tools(LINUX, ("llvm", "gdb", "libs", "typing-suite"))   # (libs: the system's zlib, sqlite3..., which native_test takes)
SUITES = Tools(LINUX, ("llvm", "typing-suite", "pypy-suite"))     # (outside suites, fetched at a fixed commit and kept in the CI's cache)
SHIP = Tools(LINUX, ("llvm", "squashfs", "libs"))
DOCS = Tools(LINUX, ("docs",))
SPEED = Tools(LINUX, ("llvm", "valgrind"))
FFI = Tools(LINUX, ("llvm", "pip"))
GCC = Tools(LINUX, ("llvm",))                       # the image's g++, with lld and llvm-symbolizer
WASM = Tools(LINUX, ("emsdk", "pip"))
MSVC = Tools(WINDOWS, ("pip",))
BOARDS = Tools(LINUX, ("arm",))                     # GCC for ARM, FreeRTOS's kernel
ARM64 = Tools(ARM, ("llvm", "pip"))
APPLE = Tools(MAC, ("pip", "stencils"))            # Xcode's clang, and Homebrew's LLVM for the JIT's stencils, which Xcode's refuses
SELF_HOSTED = (LINUX, WINDOWS, ARM, MAC)
TRANSLATED = Tools(LINUX, ("translated",))          # (the compiler as Python, which the compiler's job on Linux writes)
BOTH = Tools(LINUX, ("llvm", "both"))               # (both: the self-hosted compiler beside the OCaml one, never in its place)
DIST = {LINUX: Tools(LINUX, ("llvm", "squashfs", "dist")), ARM: Tools(ARM, ("llvm", "squashfs", "dist")), WINDOWS: Tools(WINDOWS, ("dist",)), MAC: Tools(MAC, ("dist",))}   # (dist: what is in build/dist is kept, for release.sh)
ROCQ = Tools(LINUX, ("rocq",))                      # Rocq (ci.yml pins it) and its dune, in an opam switch


@dataclass(frozen=True)
class Command:
    argv: tuple[str, ...]
    sharded: bool = False      # takes --shard K/N (tests/shard.py)
    env: tuple[tuple[str, str], ...] = ()
    # of a SAMPLE job: not every program but those whose own files changed, and on the pushes n with n % turn[0] in
    # turn[1:] a part (PARTS) of all, another one each push (sample(), below)
    turn: tuple[int, ...] = ()

    def __str__(self) -> str:
        return " ".join([*(f"{k}={v}" for k, v in self.env), *self.argv])


def py(*argv: str, sharded: bool = False, **env: str) -> Command:
    return Command(("python", *argv), sharded, tuple(env.items()))


def some(*options: str, turn: tuple[int, ...]) -> Command:
    """corpus_test on the programs of a SAMPLE job."""
    return Command(("python", "tests/corpus_test.py", *options), True, (), turn)


@dataclass(frozen=True)
class Job:
    name: str
    set: str
    tools: Tools
    commands: list[Command]    # run at once: no two may share a build directory (two ffi_tests do)
    machines: int = 1          # the sharded commands are divided among this many, the others dealt to them in turn


def corpus(name: str, set: str, tools: Tools, *options: str, machines: int = 2) -> Job:
    return Job(f"corpus-{name}", set, tools, [py("tests/corpus_test.py", *options, sharded=True)], machines)


def expect(name: str, set: str, tools: Tools, *options: str) -> Job:
    return Job(f"expect-{name}", set, tools, [py("tests/expect_test.py", *options, sharded=True)])


FRONT_END = [py(f"tests/{t}.py") for t in (
    "parser/diff_test", "parser/reject_test", "rejects_test", "warnings_test", "pedantic_test", "source_options_test", "project_file_test", "cycles_test",
    "escapes_test", "checks_test", "ranges_test", "relations_test", "opts_test", "golden_test", "readability_test")]

JOBS = [
    # the front end and the generated C++: no program is run
    Job("front-end", PUSH, FORMAL, [
        *FRONT_END,
        *(py(f"tests/{t}.py") for t in (
            "field_ranges_cost_test", "port_compiles_test", "spdx_test", "bench_originals_test", "ci_test", "no_stdio_test", "formal_test", "fmt_test", "infer_test", "annotate_test", "reuse_test", "infer_random_test", "check_counts_test", "cli_test", "mypy_test", "demos_test", "header_depth_test")),
        # (a part of them: the rest every night)
        py("tests/check_again_test.py", "--shard", "1/20"),
        py("tests/check_cache_test.py", "--shard", "1/20"),
        py("tests/shared_library_test.py", "--fraction", "10"),
        py("tests/given_out_test.py"),
        py("tests/library_store_test.py", "--parts", "files"),
        py("tests/library_store_test.py", "--parts", "programs", "--shard", "1/40"),
        py("tests/relations_again_test.py", "--shard", "1/40"),
        py("-m", "unittest", "discover", "-s", "tests/cpython-compat"),
        # every check relations removed and every range they cut has its certificate, checked outside the compiler
        py("tests/certificates.py", "--programs"),
        py("tools/unicode_tables.py", "--check"),
        py("tools/number_tables.py", "--check"),
        py("tools/private_names.py", "--check"),
        py("compiler/polypact/generate.py", "--check"),
    ], 2),
    Job("front-end-slow", NIGHT, FRONT, [
        py("tests/parser/diff_test.py", "--stdlib"),
        py("tests/hir_json_test.py", "-j", "1", sharded=True),
        py("tests/check_again_test.py", sharded=True),
        py("tests/check_cache_test.py", sharded=True),
        py("tests/shared_library_test.py", sharded=True),
        py("tests/library_store_test.py", "--parts", "programs", sharded=True),
        py("tests/relations_again_test.py", sharded=True),
        py("tests/marker_test.py"),
        py("tests/flow_test.py"),
        py("tests/flow_random_test.py", "--count", "60"),
        # (with a load for the solver alone for every program: docs/design/flow-types.md, 4)
        py("tests/flow_test.py", SNAKEHEAD_FLOW_LATE="1"),
        py("tests/flow_random_test.py", "--count", "60", SNAKEHEAD_FLOW_LATE="1"),
        py("tests/dynamic_random_test.py", "--seeds", "300:600", SNAKEHEAD_FLOW_LATE="1"),
        py("tests/flow_tables_random_test.py", "--count", "200"),
        py("tests/index_apart_random_test.py"),
        py("tests/computed_reach_random_test.py", "--seeds", "0:200"),
        py("tests/argparse_types_random_test.py", "--seeds", "0:150"),
        py("tests/argparse_fills_random_test.py", "--seeds", "0:90"),
        py("tests/open_forms_random_test.py", "--seeds", "0:150"),
        py("tests/import_types_test.py", "--every", "10", "--use", "argparse"),
        py("tests/table_calls_test.py"),
        py("tests/dynamic_random_test.py", "--seeds", "0:300"),
        py("tests/held_lists_random_test.py", "--seeds", "0:200"),
        py("tests/held_tables_random_test.py", "--seeds", "0:200"),
        py("tests/typed_loops_random_test.py", "--seeds", "0:60"),
        py("tests/stored_methods_random_test.py", "--seeds", "0:100"),
        py("tests/computed_names_random_test.py", "--seeds", "0:300"),
        py("tests/whose_random_test.py", "--seeds", "0:100"),
        py("tests/namedtuples_random_test.py", "--seeds", "0:300"),
        py("tests/function_makers_random_test.py", "--seeds", "0:300"),
        py("tests/class_proof_random_test.py", "--seeds", "0:200"),
        py("tests/infer_roundtrip_test.py", "-j", "1", sharded=True),
        py("tests/escape_forms_test.py", "--programs", "--jobs", "1", sharded=True),
    ], 2),
    # (a machine of its own: it takes every processor)
    Job("cpython-lib", NIGHT, FRONT, [py("tests/cpython_lib_test.py", "--listed"), py("tests/cpython_lib_test.py", SNAKEHEAD_VM_STD="image")]),
    # the parts of the compiler written in Python give what the OCaml ones give
    Job("selfhost", NIGHT, FORMAL, [py("tests/selfhost_test.py"), py("tests/toml_test.py"), py("tests/library_store_test.py", "--parts", "state"), py("tests/lexer_test.py"), py("tests/parser_port_test.py"), py("tests/syntax_passes_test.py"), py("tests/checker_parts_test.py"),
                                   py("tests/analyses_test.py"), py("tests/checker_replay_test.py"),
                                   # (with analyses_test's program: what CPython stores in fields is in the ranges found)
                                   py("tests/field_ranges_random_test.py", "--count", "0", "--stores", "2000")], 2),
    # the checks extracted from the proofs (formal/), on every test program; then the proofs
    # themselves, and that the extraction snakehead-formal is built with is theirs
    Job("formal-corpus", PUSH, FORMAL, [py("tests/formal_test.py", "--corpus", "--jobs", "1", sharded=True)], 3),
    Job("formal-hint-free", PUSH, FORMAL, [py("tests/formal_test.py", "--hint-free")]),
    Job("proofs", NIGHT, ROCQ, [py("tests/formal_proofs_test.py")]),
    # Linux, clang 18
    Job("dynamic-tables", NIGHT, LLVM, [py("tests/dynamic_tables_test.py", sharded=True)]),
    Job("runtime-clang", PUSH, LLVM, [py("tests/runtime_test.py"), py("tests/system_profile_test.py")]),
    Job("runtime-clang-variants", NIGHT, FFI, [
        py("tests/runtime_test.py", "--sanitize"),
        py("tests/runtime_test.py", "--store-entry"),
        py("tests/runtime_test.py", "--gc-mini"),
        py("tests/gc_mini_test.py"),
        # the collector's and the class library's own tests
        py("runtime/tests/gc/build.py"),
        py("runtime/tests/class/build.py"),
    ]),
    Job("build-clang", PUSH, DEBUG, [
        py("tests/cache_test.py"),
        py("tests/debug_test.py"),
        py("tests/notices_test.py"),
        py("tests/argv_test.py"),
        py("tests/output_test.py"),
        py("tests/hash_seed_test.py"),
        py("tests/header_depth_test.py", "--layout", "gcc"),
    ], 2),
    Job("programs-clang", PUSH, DEBUG, [
        py("tests/native_test.py", "--fetch"),
        py("tests/stubgen_test.py"),
        py("tests/log_env_test.py"),
        py("tests/vm_test.py"),
        py("tests/io_test.py"),
        py("tests/repl_tty_test.py"),
        py("tests/border_test.py"), py("tests/border_test.py", "--stress"),
        # (a push does not fail for github.com's sake: run() says that it was skipped, and by night a failed fetch fails)
        py("tests/typing_suite.py", "--skip-unfetched"),
    ]),
    # what others wrote to test a type checker and a Python, held against what each test gave before (tests/ratchet.py)
    Job("suites", NIGHT, SUITES, [py("tests/typing_suite.py"), py("tests/pypy_apptests.py")]),
    Job("suites-cpp", TURN[2], SUITES, [py("tests/pypy_apptests.py", "--engine", "cpp")]),
    # the forms to distribute, and what they are packed in: one shvm for both (AppImage's runtime is fetched)
    Job("ship-linux", NIGHT, SHIP, [py("tests/build_kinds_test.py", "--pack")]),
    # the documentation as Sphinx builds it: links, anchors, tables of contents
    Job("docs", PUSH, DOCS, [py("tests/docs_test.py")]),
    # stdlib/re against CPython's re, compiled and on the register VM
    Job("re", PUSH, LLVM, [
        py("tests/re_test.py", "--random", "50000"),
        py("tests/re_test.py", "--vm", "--build", "build/re_test_vm", "--random", "20000", "--seed", "2"),
        # (and on the VM with the engine compiled to C++, as `snakehead run` has it: docs/design/stdlib-so.md)
        py("tests/re_test.py", "--vm", "--build", "build/re_test_std", "--random", "20000", "--seed", "3", SNAKEHEAD_VM_STD="image"),
        py("tests/std_so_test.py"),
    ]),
    # modules loaded while a program runs: the same as CPython, and damaged images under AddressSanitizer
    Job("loading", PUSH, LLVM, [
        py("tests/loading_test.py", "--fuzz", "5000"),
        py("tests/loading_test.py", "--compiled", "--fuzz", "2000", "--corpus", "2", SNAKEHEAD_VM_JIT="1"),   # (programs compiled to C++, which hold the VM)
    ]),
    Job("loading-checks", NIGHT, LLVM, [
        py("tests/loading_test.py", "--fuzz", "20000"),
        py("tests/loading_test.py", "--sanitize", "address", "--fuzz", "6000", "--seed", "2", "--corpus", "12"),
        py("tests/loading_test.py", "--gc", "checked", "--fuzz", "300", "--corpus", "12"),
        py("tests/loading_test.py", "--compiled", "--release", "--fuzz", "300", "--corpus", "12"),
        py("tests/loading_test.py", "--native", "--corpus", "12"),   # (modules compiled to C++ too)
        py("tests/loading_test.py", "--native", "--release", "--corpus", "40"),
        py("tests/loading_test.py", "--native", "--vm", "--corpus", "12"),
        py("tests/loading_test.py", "--compiled", "--stress", "--fuzz", "0", "--corpus", "40"),
        # the program's tests on the VM, and against its compiled C++
        py("tests/test_command_test.py"),
        py("tests/pytested_test.py"),
    ]),
    Job("ffi-linux", PUSH, FFI, [
        py("tests/ffi_test.py", "--cc", "clang", "--cc", "gcc"),
        # the documentation's programs, on CPython (the FFI one with cffi) and the register VM
        py("tests/docs_examples_test.py"),
    ]),
    Job("modules-clang", NIGHT, FFI, [
        py("tests/ffi_test.py", "--cc", "clang", "--modules"),
        py("tests/cache_test.py", "--modules"),
        py("tests/expect_test.py", "--modules", sharded=True),
    ]),
    # instructions a frame of the loads a host drives, against bench/host_frames/figures.json
    Job("speed", NIGHT, SPEED, [py("bench/host_frames/speed.py"), py("bench/log/cost.py")]),
    Job("memory", NIGHT, LLVM, [py("tests/memory_test.py"), py("tests/memory_rounds_test.py")]),
    Job("int-fuzz", NIGHT, LLVM, [
        py("tests/int_fuzz_test.py", "--count", "6", "-j", "2"),
        py("tests/int_fuzz_test.py", "--release", "--count", "6", "--seed", "100", "-j", "2"),
        py("tests/int_word_fuzz_test.py", "--count", "8", "-j", "2"),
        py("tests/int_word_fuzz_test.py", "--release", "--count", "4", "--seed", "100", "-j", "2"),
    ]),
    expect("clang", PUSH, LLVM),
    expect("clang-stress", NIGHT, LLVM, "--stress"),
    corpus("clang", PUSH, LLVM, "--cc", "clang", machines=6),
    corpus("clang-modules", TURN[0], LLVM, "--cc", "clang", "--modules", machines=3),
    # two checks in one build: every proven range checked where it runs, and every store through the store entry, a shared
    # cycle at the end (tests/planted_test.py: each still finds its fault beside the other). The programs with threads,
    # whose store entry is always on, take the ranges alone. (Freed cells are filled in every dev build)
    Job("corpus-clang-checks", TURN[2], LLVM, [
        py("tests/planted_test.py"),
        py("tests/corpus_test.py", "--cc", "clang", "--store-entry", "--assert-ranges", sharded=True),
        py("tests/corpus_test.py", "--cc", "clang", "--threads", "--assert-ranges", sharded=True),
    ], 2),
    corpus("clang-assert-wrapping", WEEK, LLVM, "--cc", "clang", "--assert-wrapping"),
    # the program as written, without the rewrites of the HIR (docs/design/hir-opt.md): the other corpus jobs
    # and the VM's below run it rewritten
    corpus("clang-no-opt", WEEK, LLVM, "--cc", "clang", "--no-opt", machines=3),
    # (the VM's JIT: every function compiled at its first call, and in the other job none)
    # (the two of the corpus on a machine each: at once on one they took twice as long)
    Job("vm-corpus", PUSH, LLVM, [py("tests/vm_test.py", "--corpus", SNAKEHEAD_VM_JIT="1"),
                                  py("tests/vm_test.py", "--corpus", "--gc", "checked", SNAKEHEAD_VM_JIT="1"), py("tests/vm_jit_test.py"), py("tests/vm_fixed_test.py"),
                                  py("tests/vm_inline_test.py", "--seeds", "60"),
                                  py("tests/str_grow_random_test.py"), py("tests/vm_record_test.py"), py("tests/branch_random_test.py"),
                                  py("tests/inline_test.py", "--seeds", "12")], 2),
    # MIR's JIT, which a shvm has that is built with --mir (docs/design/mir-vm.md): one script, as its tests want the machine for themselves
    Job("vm-mir", PUSH, LLVM, [py("tests/vm_mir_test.py")]),
    Job("vm-mir-checks", NIGHT, LLVM, [py("tests/vm_mir_test.py", "--set", "checks")]),
    Job("vm-mir-gcc", NIGHT, LLVM, [py("tests/vm_mir_test.py", "--cxx", "g++", "--seeds", "30")]),   # (a clang for the JIT's stencils alone)
    # (the boards' collector, whole: the VM here has the incremental one by itself)
    Job("vm-corpus-mini", NIGHT, LLVM, [py("tests/vm_test.py", "--corpus", "--gc", "mini", SNAKEHEAD_VM_JIT="1")]),
    Job("vm-corpus-no-opt", NIGHT, LLVM, [py("tests/vm_test.py", "--corpus", SNAKEHEAD_NO_OPT="1", SNAKEHEAD_VM_INLINE="0", SNAKEHEAD_VM_JIT="off")]),   # (a machine of its own: one build directory)
    # the tests' programs without their hints: every one on the VM, and some compiled, others in each run
    Job("hints-out", TURN[1], LLVM, [py("tests/hints_out_test.py", "--native", "60")]),
    Job("vm-asan", NIGHT, LLVM, [py("tests/vm_test.py", "--sanitize", "address", "--gc", "mini")]),
    corpus("clang-stress", TURN[0], LLVM, "--cc", "clang", "--stress", machines=4),
    # every program as one that imports threading: a store into a shared object that does not publish is fatal
    corpus("clang-all-threads", TURN[1], LLVM, "--cc", "clang", "--all-threads", "--stress", machines=4),
    corpus("clang-one-thread", WEEK, LLVM, "--cc", "clang", "--all-threads", "--one-thread", machines=2),
    corpus("clang-share-at-call", TURN[2], LLVM, "--cc", "clang", "--all-threads", "--share-at-call", "--stress", machines=4),
    # threads (SPEC.md 5.3), under the sanitizers; --stress: a cycle of the shared heap at every safe point
    Job("threads-clang", TURN[1], FFI, [
        py("tests/stop_model_test.py"),
        py("tests/lend_model_test.py"),
        py("tests/open_model_test.py"),
        py("tests/threads_alone_test.py"),
        py("tests/host_shares_test.py"),
        py("tests/runtime_test.py", "--tsan", "--only", "threads"),
        py("tests/runtime_test.py", "--sanitize", "--only", "threads"),
        py("runtime/tests/gc/build.py", "--tsan"),
        py("tests/corpus_test.py", "--cc", "clang", "--threads", "--sanitize", "thread", sharded=True),
        py("tests/corpus_test.py", "--cc", "clang", "--threads", "--sanitize", "thread", "--stress", sharded=True),
        py("tests/corpus_test.py", "--cc", "clang", "--threads", "--sanitize", "address", "--stress", sharded=True),
    ], 2),
    Job("threads-clang-builds", TURN[1], FFI, [
        # (few programs are for --racy: not sharded)
        py("tests/corpus_test.py", "--cc", "clang", "--racy", "--sanitize", "thread"),
        py("tests/corpus_test.py", "--cc", "clang", "--racy", "--sanitize", "thread", "--stress"),
        py("tests/corpus_test.py", "--cc", "clang", "--racy", "--sanitize", "address", "--stress"),
        py("tests/corpus_test.py", "--cc", "clang", "--threads", "--release", sharded=True),
        # the optimiser with the runtime's debug checks, which a release build leaves out
        py("tests/corpus_test.py", "--cc", "clang", "--threads", "--release", "--debug-checks", sharded=True),
        py("tests/corpus_test.py", "--cc", "clang", "--threads", "--no-bigint", sharded=True),
        py("tests/corpus_test.py", "--cc", "clang", "--threads", sharded=True, SNAKEHEAD_CLANG_FLAGS="-DSNAKEHEAD_GC_FULL_STOP"),
    ], 3),
    Job("threads-gcc", TURN[0], GCC, [
        py("tests/runtime_test.py", "--cc", "gcc", "--tsan", "--only", "threads"),
        py("tests/corpus_test.py", "--cc", "gcc", "--threads", "--sanitize", "thread"),
    ]),
    # random operations and programs against CPython, of fixed seeds
    Job("random-clang", NIGHT, LLVM, [
        py("tests/model_test.py", "--seed", "1", "--count", "100"),
        py("tests/model_test.py", "--seed", "1", "--count", "3", "--steps", "150", "--sanitize", "--stress"),
        py("tests/model_test.py", "--seed", "1", "--count", "60", "--vm"),
        py("tests/ranges_random_test.py", "--seed", "1", "--count", "20"),
        py("tests/field_ranges_random_test.py", "--seed", "1", "--count", "20"),
        py("tests/entry_facts_random_test.py", "--seed", "1", "--count", "20"),
        py("tests/quick_loops_random_test.py", "--seeds", "0:20"),
        py("tests/quick_random_test.py", "--seeds", "0:2"),
        py("tests/generic_optional_random_test.py", "--seeds", "0:20", "--vm"),
        py("tests/generic_optional_random_test.py", "--seeds", "0:6", "--stress"),
        py("tests/escape_forms_test.py", "--build"),
    ]),
    Job("random-gcc", NIGHT, GCC, [
        py("tests/model_test.py", "--seed", "1", "--count", "60", "--cc", "gcc", "--release"),
        py("tests/ranges_random_test.py", "--seed", "1", "--count", "20", "--cc", "gcc", "--release", "--no-assert"),
        py("tests/field_ranges_random_test.py", "--seed", "1", "--count", "20", "--cc", "gcc", "--release", "--no-assert"),
    ]),
    # Linux, GCC (the header form)
    Job("runtime-gcc", NIGHT, GCC, [
        py("tests/runtime_test.py", "--cc", "gcc"),
        py("tests/runtime_test.py", "--cc", "gcc", "--sanitize"),
        py("tests/cache_test.py", "--cc", "gcc"),
        py("tests/io_test.py", "--cc", "gcc", "--no-vm"),
    ]),
    expect("gcc", TURN[2], GCC, "--cc", "gcc"),
    # (with another seed than the other jobs': nothing but the order of a set of strs depends on it)
    corpus("gcc", TURN[2], GCC, "--cc", "gcc", "--hash-seed", "20261226", machines=3),
    # Windows, MSVC
    Job("front-end-windows", TURN[0], MSVC, [*FRONT_END, py("tests/fmt_test.py")]),
    Job("build-msvc", NIGHT, MSVC, [
        py("tests/argv_test.py", "--cc", "msvc"),
        py("tests/native_test.py", "--cc", "msvc", "--fetch"),
        py("tests/output_test.py", "--cc", "msvc"),
        py("tests/cache_test.py", "--cc", "msvc"),
        py("tests/ffi_test.py", "--cc", "msvc"),
        py("tests/io_test.py", "--cc", "msvc", "--no-vm"),
        py("tests/hash_seed_test.py", "--cc", "msvc", "--no-vm"),
        # (shvm with the image's clang++, which finds MSVC's libraries; of vm_test the REPL alone)
        py("tests/build_kinds_test.py", "--kind", "bytecode", "--kind", "bundle", "--vm-cases"),
        py("tests/vm_test.py", "--repl"),
    ]),
    # (the C++ of hosts read by the image's clang with MSVC's headers, without C++ modules)
    Job("stubgen-windows", TURN[0], MSVC, [py("tests/stubgen_test.py", "--hosts")]),
    Job("modules-msvc", NIGHT, MSVC, [
        py("tests/cache_test.py", "--cc", "msvc", "--modules"),
        py("tests/ffi_test.py", "--cc", "msvc", "--modules"),
        py("tests/expect_test.py", "--cc", "msvc", "--modules", sharded=True),
    ]),
    Job("probe-msvc", BY_HAND, MSVC, [py("tests/probe_msvc.py")]),
    expect("msvc", TURN[1], MSVC, "--cc", "msvc"),
    corpus("msvc", TURN[1], MSVC, "--cc", "msvc", machines=4),
    corpus("msvc-modules", TURN[2], MSVC, "--cc", "msvc", "--modules", machines=4),
    # (the release profile alone: corpus-msvc runs these programs in the dev profile, as all others. Link-time code
    # generation of the runtime in each: an hour on one machine)
    Job("threads-msvc", TURN[0], MSVC, [py("tests/corpus_test.py", "--cc", "msvc", "--threads", "--release", sharded=True)], 3),
    # (all programs as MSVC optimises them, which it did wrong in 0.4.2: int.to_bytes(). Without link-time code generation, minutes a program, which
    # threads-msvc has: the fault was there without it too)
    Job("corpus-msvc-release", TURN[0], MSVC, [py("tests/corpus_test.py", "--cc", "msvc", "--release", sharded=True, _CL_="/GL-")], 6),
    # arm64 Linux: the VM's JIT, whose code is another there, and what depends on the processor's order of memory (threads)
    Job("arm64", NIGHT, ARM64, [
        py("tests/runtime_test.py"),
        py("runtime/tests/gc/build.py"),
        py("tests/vm_jit_test.py", SNAKEHEAD_SHVM_JIT="1"),
        py("tests/vm_test.py", "--corpus", SNAKEHEAD_VM_JIT="1"),
        py("tests/loading_test.py", "--compiled", "--fuzz", "300", "--corpus", "12", SNAKEHEAD_VM_JIT="1"),
        py("tests/corpus_test.py", "--cc", "clang", "--threads", sharded=True),
        py("tests/corpus_test.py", "--cc", "clang", "--threads", "--release", sharded=True),
    ], 2),
    corpus("arm64", TURN[0], ARM64, "--cc", "clang", machines=4),
    # macOS: in no set, as GitHub does not always give a Mac, for which a release would wait. night.sh starts it on Sundays, a run of its own
    Job("macos", BY_HAND, APPLE, [
        py("runtime/tests/gc/build.py"),
        # (SNAKEHEAD_SHVM_JIT: no JIT is an error, not a note; not for vm_test, which builds VMs that have none)
        py("tests/vm_jit_test.py", SNAKEHEAD_SHVM_JIT="1"),
        # (some of its hosts are C++ modules, which Xcode's clang does not compile)
        py("tests/vm_test.py", SNAKEHEAD_VM_JIT="1", CXX="/opt/homebrew/opt/llvm@18/bin/clang++"),
        py("tests/stubgen_test.py", "--hosts"),
        py("tests/corpus_test.py", "--cc", "clang", "--threads", sharded=True),
        py("tests/corpus_test.py", "--cc", "clang", "--only", "std_", sharded=True),
    ], 2),
    Job("stubgen-macos", BY_HAND, APPLE, [py("tests/stubgen_test.py", "--hosts")]),   # (of `macos`, for a change of stubgen)
    # Windows with the image's clang: a release links by lld-link's ThinLTO, which no other job does
    Job("clang-windows", NIGHT, MSVC, [py("tests/release_link_test.py")]),
    # WebAssembly: Emscripten, run by node
    Job("build-wasm", NIGHT, WASM, [
        py("tests/ffi_test.py", "--cc", "wasm"),
        py("tests/system_profile_test.py", "--cc", "emscripten"),
        py("tests/notices_test.py", "--cc", "wasm"),
        py("tests/build_kinds_test.py", "--kind", "wasm"),
    ]),
    expect("wasm", NIGHT, WASM, "--cc", "wasm"),
    corpus("wasm", NIGHT, WASM, "--cc", "wasm", machines=4),
    # on each push, of what else runs by night (docs/design/ci.md): each of the two takes a part of all in its turn
    Job("sample-msvc", SAMPLE, MSVC, [
        some("--cc", "msvc", turn=(2, 0)),
        some("--cc", "msvc", "--modules", turn=(2, 1)),
    ], 4),   # (they start last, after Windows' compiler)
    Job("sample-wasm", SAMPLE, WASM, [some("--cc", "wasm", turn=(1, 0))], 2),
    Job("sample-linux", SAMPLE, LLVM, [
        some("--cc", "clang", "--all-threads", "--stress", turn=(4, 0, 1, 2)),
        some("--cc", "gcc", turn=(4, 3)),
        some("--cc", "clang", "--modules", turn=(1,)),
        some("--cc", "clang", "--store-entry", "--assert-ranges", turn=(1,)),
    ], 3),
    # a change of the OCaml that cannot be translated, or whose Python Snakehead refuses, is found by its own push
    Job("translated", PUSH, TRANSLATED, [py("tools/self_host.py", "--translated", "--check")]),
    # the self-hosted compiler gives what the OCaml one gives (docs/design/self-hosting-front.md)
    Job("self-host", WEEK, BOTH, [py("tests/self_host_test.py", sharded=True)], 4),
    # the files of a release (docs/releases.md): each made on its system, and tried by itself. What a release's run leaves is what
    # release.sh puts on GitHub, so these are never carried. macOS's is in no set, as `macos`: by hand, for the commit of the release
    *(Job(f"dist-{name}", BY_HAND if system == MAC else WEEK, DIST[system], [py("tests/dist_test.py")])
      for name, system in (("linux", LINUX), ("arm64", ARM), ("windows", WINDOWS), ("macos", MAC))),
    # the microcontroller boards still build (gba, qemu-mps2; not the PlayStation's or the Pico's): nothing is run
    Job("boards", WEEK, BOARDS, [py("tests/mcu_build_test.py")]),
]
assert len({j.name for j in JOBS}) == len(JOBS) and {j.set for j in JOBS} == {PUSH, SAMPLE, NIGHT, *TURN, WEEK} | ({BY_HAND} & {j.set for j in JOBS})


# -- the matrix --------------------------------------------------------------------------------

SETS: dict[str, tuple[str, ...]] = {
    PUSH: (PUSH, SAMPLE), "fast": (PUSH, SAMPLE), **{t: (NIGHT, t) for t in TURN}, FULL: (PUSH, NIGHT, *TURN, WEEK), RELEASE: (PUSH, NIGHT, *TURN, WEEK)}   # (what SAMPLE has is in the others whole)


def select(words: str) -> tuple[list[Job], int]:
    """The jobs [words] name (sets, names and patterns), and the repeat count (xN)."""
    repeat, chosen = 1, set()
    for w in words.split():
        if re.fullmatch(r"x[0-9]{1,3}", w):
            repeat = max(1, int(w[1:]))
            continue
        found = {j.name for j in JOBS if j.set in SETS.get(w, ()) or w not in SETS and fnmatch.fnmatchcase(j.name, w)}
        if not found:
            raise SystemExit(f"no CI job is named {w!r}: python .github/ci/ci.py list")
        chosen |= found
    if not chosen:
        raise SystemExit(f"{words!r} names no CI job: python .github/ci/ci.py list")
    return [j for j in JOBS if j.name in chosen], repeat


def requested() -> str:
    """The words for select(), from the workflow's event (the environment ci.yml sets)."""
    if os.environ.get("CI_EVENT", "") == "workflow_dispatch":
        return f"{os.environ['CI_INPUT_JOBS']} x{int(os.environ['CI_INPUT_REPEAT'])}"
    trailer = re.search(r"^CI-Jobs:(.+)$", os.environ.get("CI_MESSAGE", ""), re.MULTILINE)
    words = trailer.group(1).strip() if trailer else PUSH
    sets = " ".join(w for w in words.split() if w != BY_SELF_HOST)
    # (a branch merged into a release branch may end with a CI-Jobs commit of its own: there it can ask for a set, not for less)
    return words if os.environ.get("CI_BRANCH", "") not in RELEASE_BRANCHES or sets in SETS else PUSH


# A run has more jobs than GitHub runs at once: those of many minutes are started first, those of a few last, or a run waits at its end
# for a long one that began late. About how many minutes a job's longest part takes (the runs of 2027-01-01); only the order is of it
MINUTES = {
    "selfhost": 59, "front-end-slow": 55, "loading-checks": 44, "threads-clang-builds": 42, "corpus-clang-all-threads": 41, "threads-msvc": 39, "corpus-msvc-release": 60, "corpus-gcc": 37,
    "threads-clang": 35, "cpython-lib": 35, "corpus-clang-share-at-call": 31, "corpus-msvc-modules": 30, "front-end-windows": 29, "corpus-clang-one-thread": 28,
    "corpus-clang-stress": 26, "corpus-msvc": 25, "build-msvc": 24, "corpus-clang-checks": 21, "arm64": 20, "corpus-clang-modules": 20, "corpus-wasm": 20, "dynamic-tables": 18,
    "corpus-clang-no-opt": 16, "corpus-clang-assert-wrapping": 16, "vm-corpus-mini": 15, "front-end": 13, "vm-corpus": 13, "formal-corpus": 13, "corpus-arm64": 13,
    "programs-clang": 11, "build-clang": 11, "corpus-clang": 11,
    "docs": 1, "re": 8, "loading": 7, "runtime-clang": 3, "expect-clang": 6, "formal-hint-free": 7, "memory": 1, "proofs": 3, "suites": 3, "speed": 3, "build-wasm": 3}
USUAL = 10   # (a job that is not there)
STAGES = (*(stage for _, stage in SYSTEMS.values()), "later")   # (ci.yml's jobs that run these: a matrix each, "" for one with nothing in it)


def matrix_text(entries: list[dict[str, Any]]) -> str:
    return json.dumps({"include": entries}) if entries else ""


def matrix() -> int:
    asked = requested().split()
    by_self_host = BY_SELF_HOST in asked or RELEASE_BY_SELF_HOST and bool({RELEASE, FULL} & set(asked))
    words = " ".join(w for w in asked if w != BY_SELF_HOST)
    jobs, repeat = select(words)

    def entries(jobs: list[Job]) -> list[dict[str, object]]:
        return [{"job": j.name, "os": j.tools.os, "tools": " ".join(j.tools.names),
                 "shard": f"{k}/{j.machines}", "repeat": repeat,
                 "title": j.name + (f" {k}/{j.machines}" if j.machines > 1 else "") + (f" x{repeat}" if repeat > 1 else "")}
                for j in jobs for k in range(1, j.machines + 1)]

    # a release: what is after the push set waits for it, and does not run if it fails
    staged = RELEASE in words.split() and any(j.set == PUSH for j in jobs)
    first = sorted((j for j in jobs if not staged or j.set == PUSH), key=lambda j: -MINUTES.get(j.name, USUAL))
    later = entries(sorted((j for j in jobs if staged and j.set != PUSH), key=lambda j: -MINUTES.get(j.name, USUAL)))
    # whether a commit that passes this run may be tagged: every job of every set is in it
    whole = {j.name for j in jobs} >= {j.name for j in select(FULL)[0]} and (by_self_host or not RELEASE_BY_SELF_HOST)
    self_hosted = [s for s in SELF_HOSTED if any(j.tools.os == s and (by_self_host or {"dist", "both"} & set(j.tools.names)) for j in jobs)]
    outputs = {"systems": json.dumps(sorted({j.tools.os for j in jobs})),
               **{stage: matrix_text(entries([j for j in first if j.tools.os == system])) for system, (_, stage) in SYSTEMS.items()},
               "later": matrix_text(later),
               "sample": json.dumps(any(j.set == SAMPLE for j in jobs)),
               "carry": json.dumps(bool(set(words.split()) & set(CARRYING)) and repeat == 1),
               "whole": json.dumps(whole),
               "self_host": json.dumps(self_hosted) if self_hosted else "",
               "translate": json.dumps(bool(self_hosted) or any("translated" in j.tools.names for j in jobs)),
               "compiler": "self-host" if by_self_host else "ocaml",
               **{f"{stage}_parallel": str(AT_NIGHT[i] if set(words.split()) & set(TURN) else 256) for i, stage in enumerate(("test", "windows"))}}
    write_outputs(outputs)
    print("\n".join([*(str(e["title"]) for e in entries(first)), *(f"{e['title']} (later)" for e in later)]))
    return 0


# -- results that carry over --------------------------------------------------------------------
#
# A job's part has a key: a digest of the commit's files but those the job cannot see, its commands, and the runner's
# image. A part that passed leaves an artifact of that name, passed-JOB-K-of-N-KEY, one that failed failed-..., and one that
# passed STEADY times over steady-...: a run that may carry (CARRYING) leaves out a part whose key has passed. A corpus job also
# has a key without the compiler and the programs, and leaves an artifact of that key with the keys of its programs (corpus_test
# --record): so a compiler that generates the same C++ for a program carries that program's result.

CARRYING = (RELEASE, PUSH, *TURN)   # (never `full`, on Sundays: what a carried result hides is found there)
STEADY = 20                      # a key that has failed too, a fault that shows by chance, is carried after so many passes in a row
KEPT_DAYS = 14
# what a job does not see, unless it is among the jobs named: any other file is in every key, a new one as well
UNSEEN = (
    (r"(docs/|README\.md$|COMPILER\.md$|SPEC\.md$|LICENSE$|\.gitignore$)", ("docs", "ffi-linux", "front-end-slow", "front-end")),
    (r"tests/golden/", ("front-end", "front-end-windows")),
    (r"(bench|demos|backend)/", ("front-end", "selfhost", "speed")),
    (r"formal/", ("front-end", "formal-*", "proofs")),
    # (the release's number, in a file of its own)
    (r"compiler/ocaml/src/cli/version\.ml$", ("front-end",)),
)
# and what a program's result does not see, whose own key has the C++ generated for it: the compiler up to that C++, the
# programs, the tests that are not corpus_test's
UNSEEN_BY_PROGRAMS = re.compile(
    r"compiler/(python|polypact)/|compiler/ocaml/(tests|formal)/|compiler/ocaml/src/(syntax|h1|hir|hirjson|semantic|opt|lower|cpp|fmt|term|formal)/"
    r"|stdlib/(?!.*_build\.py$).*\.py$|tests/|tools/|mypy\.ini$|snakehead-formal\.opam$")
FETCHES = ("programs-clang", "build-msvc", "ship-linux", "suites", "suites-cpp",   # (from the network: never carried)
           "dist-linux", "dist-arm64", "dist-windows", "dist-macos", "self-host")   # (and what leaves a file that is asked for by its commit)


@cache
def tree() -> tuple[tuple[str, str], ...]:
    """Each file of HEAD with its blob; snakehead.opam without the version's number."""
    def git(*argv: str) -> str:
        return subprocess.run(["git", *argv], cwd=ROOT, capture_output=True, check=True, text=True, encoding="utf-8").stdout

    files = []
    for entry in git("ls-tree", "-r", "-z", "HEAD").split("\0")[:-1]:
        what, path = entry.split("\t", 1)
        if path == "snakehead.opam":
            what = re.sub(r"(?m)^version:.*$", "", git("show", f"HEAD:{path}"))
        files.append((path, what))
    return tuple(files)


def digest(parts: Iterable[str]) -> str:
    return hashlib.sha256("\0".join(parts).encode()).hexdigest()[:24]


@cache
def groups(files: tuple[tuple[str, str], ...]) -> dict[tuple[tuple[int, ...], bool], str]:
    """The files by the rules of UNSEEN that match them, and whether UNSEEN_BY_PROGRAMS does: a digest of each group."""
    found: dict[tuple[tuple[int, ...], bool], list[str]] = defaultdict(list)
    for path, what in files:
        rules = tuple(i for i, (pattern, _) in enumerate(UNSEEN) if re.match(pattern, path))
        found[rules, UNSEEN_BY_PROGRAMS.match(path) is not None].append(f"{path} {what}")
    return {group: digest(of) for group, of in found.items()}


def seen(job: Job, by_programs: bool) -> list[str]:
    return [f"{group} {what}" for group, what in sorted(groups(tree()).items())
            if all(any(fnmatch.fnmatchcase(job.name, j) for j in UNSEEN[i][1]) for i in group[0]) and not (by_programs and group[1])]


def tested_by(job: Job) -> str:
    """A result is of the compiler that gave it."""
    return "self-host" if os.environ.get("CI_COMPILER") == "self-host" and job.tools.os in SELF_HOSTED and "both" not in job.tools.names else "1"


def key(job: Job, part: str, image: str) -> str:
    return digest([tested_by(job), job.name, part, image, *(str(c) for c in job.commands), *seen(job, False)])


@cache
def local_imports(script: str) -> frozenset[str]:
    """The files of tests/ a script is made of."""
    found: set[str] = set()
    todo = [script]
    while todo:
        path = todo.pop()
        if path in found or not (ROOT / path).is_file():
            continue
        found.add(path)
        for a, b in re.findall(r"^\s*(?:import (\w+)|from (\w+) import)", (ROOT / path).read_text(encoding="utf-8"), re.MULTILINE):
            todo.append(f"tests/{a or b}.py")
    return frozenset(found)


def programs_key(job: Job, image: str) -> str:
    """The key of what a corpus job's programs have in common."""
    mine = local_imports("tests/corpus_test.py")
    # (the commands: what they give a program as it runs is in no program's own key)
    return digest([tested_by(job), job.name, image, *(str(c) for c in job.commands), *seen(job, True), *(f"{p} {what}" for p, what in tree() if p in mine)])


def image() -> str:
    """The runner's image: GitHub's machines say it."""
    return f"{os.environ.get('ImageOS', '')} {os.environ.get('ImageVersion', '')}".strip()


def api(path: str) -> bytes:
    return subprocess.run(["gh", "api", f"repos/{os.environ['GITHUB_REPOSITORY']}/actions/{path}"], capture_output=True, check=True).stdout


def artifacts(name: str) -> list[dict[str, Any]]:
    """The artifacts of that name that are still kept, the newest first."""
    found = [a for a in json.loads(api(f"artifacts?name={name}&per_page=100"))["artifacts"] if not a["expired"]]
    return sorted(found, key=lambda a: str(a["created_at"]), reverse=True)


def unpacked(artifact: dict[str, Any]) -> dict[str, Any]:
    with zipfile.ZipFile(io.BytesIO(api(f"artifacts/{artifact['id']}/zip"))) as z:
        return dict(json.loads(z.read(z.namelist()[0])))


def part_name(job: str, part: str) -> str:
    return f"{job}-{part.replace('/', '-of-')}"


def verdict(name: str) -> tuple[str, str]:
    """What is known of a part by its name and key: ("passed", the run), ("flaky", why) or ("", "")."""
    passed, failed, steady = (artifacts(f"{what}-{name}") for what in ("passed", "failed", "steady"))
    if failed and passed and not (steady and steady[0]["created_at"] > failed[0]["created_at"]):
        return "flaky", f"run {passed[0]['workflow_run']['id']} passed, run {failed[0]['workflow_run']['id']} failed"
    return ("passed", f"run {passed[0]['workflow_run']['id']}, {passed[0]['workflow_run']['head_sha'][:12]}") if passed and not failed or steady and passed else ("", "")


def carry(images: Path) -> int:
    """The matrices of the plan without the parts that have passed already, and a line for each of those."""
    known = {f.stem: f.read_text(encoding="utf-8").strip() for f in images.rglob("*.txt")}
    # (the other systems' compilers take minutes, for which the Linux jobs do not wait: their images are the last ones that a run saw)
    for system in {e["os"] for stage in STAGES if (text := os.environ.get(f"CI_{stage.upper()}", "")) for e in json.loads(text)["include"]} - known.keys():
        if seen := artifacts(f"image-{system}"):
            with zipfile.ZipFile(io.BytesIO(api(f"artifacts/{seen[0]['id']}/zip"))) as z:
                known[system] = z.read(z.namelist()[0]).decode().strip()
    jobs = {j.name: j for j in JOBS}
    outputs, rows = {}, []

    def look(entry: dict[str, Any]) -> tuple[dict[str, Any], str, str]:
        job = jobs[entry["job"]]
        if job.name in FETCHES or job.set == SAMPLE or not known.get(entry["os"]):
            return entry, "", ""
        return (entry, *verdict(part_name(job.name, entry["shard"]) + "-" + key(job, entry["shard"], known[entry["os"]])))

    for which, text in ((stage, os.environ.get(f"CI_{stage.upper()}", "")) for stage in STAGES):
        with ThreadPoolExecutor(8) as pool:
            looked = list(pool.map(look, json.loads(text)["include"] if text else []))
        rows += [f"| {e['title']} | {'carried from ' + why if how == 'passed' else 'runs here' + (f': flaky, {why}' if how else '')} |" for e, how, why in looked]
        left = [e for e, how, _ in looked if how != "passed"]
        outputs[which] = matrix_text(left)
    text = "\n".join(["| job | its result |", "|---|---|", *rows])
    print(text)
    write_outputs(outputs)
    if "GITHUB_STEP_SUMMARY" in os.environ:
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f:
            f.write(text + "\n")
    return 0


def green(needs: dict[str, dict[str, Any]]) -> bool:
    """Whether a run is green, from ci.yml's `needs`: each stage passed, or was left out because every result of it was carried
    (or there was nothing in it). A stage that was skipped for any other reason is no pass."""
    plan, looked = needs["plan"], needs["compiler"].get("outputs", {})
    if plan["result"] != "success":
        return False
    for system, (compiler, _) in SYSTEMS.items():
        # (Linux' also translates the self-hosted one, for every system)
        there = system in json.loads(plan["outputs"]["systems"]) or system == LINUX and plan["outputs"].get("self_host")
        if needs[compiler]["result"] != ("success" if there else "skipped"):
            print(f"{compiler}: {needs[compiler]['result']}")
            return False
    wanted = json.loads(plan["outputs"].get("self_host") or "[]")
    for system, (compiler, _) in SYSTEMS.items():
        job = compiler.replace("compiler", "self-host")
        if (built := needs.get(job, {"result": "skipped"})["result"]) != ("success" if system in wanted else "skipped"):
            print(f"{job}: {built}")
            return False
    for stage in STAGES:
        planned = plan["outputs"].get(stage, "")
        left = looked.get(stage, "") if planned and looked.get("carried") == "success" else planned
        if needs[stage]["result"] != ("success" if left else "skipped"):
            print(f"{stage}: {needs[stage]['result']}")
            return False
    return True


def write_outputs(outputs: dict[str, str]) -> None:
    with open(os.environ.get("GITHUB_OUTPUT", os.devnull), "a", encoding="utf-8") as f:
        f.writelines(f"{k}={v}\n" for k, v in outputs.items())


def verify(images: list[str]) -> int:
    """Whether every part of every job has passed for HEAD's files, under one of [images], and where."""
    missing = 0
    for job in select(FULL)[0]:
        for part in (f"{k}/{job.machines}" for k in range(1, job.machines + 1)):
            found = [v for i in images for v in [verdict(f"{part_name(job.name, part)}-{key(job, part, i)}")] if v[0]]
            passed = next((why for how, why in found if how == "passed"), "")
            missing += not passed
            print(f"{'passed ' if passed else 'MISSING'} {job.name} {part}  {passed or ''.join(why for _, why in found)}")
    print("every job has passed for these files" if not missing else f"{missing} parts have not")
    return 1 if missing else 0


def known_programs(job: Job) -> tuple[dict[str, str], set[str]]:
    """The keys of the job's programs that passed before, each with the run, and those that failed as well and are not steady since."""
    name = f"programs-{job.name}-{programs_key(job, image())}"
    kept = [a for k in range(1, job.machines + 1) for a in artifacts(f"{name}-{k}")]
    passed: dict[str, str] = {}
    flaky: set[str] = set()
    for a in sorted(kept, key=lambda a: str(a["created_at"]))[-60:]:
        found = unpacked(a)
        flaky |= set(found["failed"])
        if found["steady"]:
            flaky -= set(found["passed"])
        passed |= {k: f"run {a['workflow_run']['id']}" for k in found["passed"]}
    return passed, flaky


# -- the programs of a push ----------------------------------------------------------------------

PLAN = ROOT / "build" / "ci-plan"
PARTS = 7


def last_plans(branch: str) -> tuple[int, str]:
    """How many pushes of [branch] had a sample before this one, and the last commit whose run was green ("": none).
    Each run leaves its number in an artifact, push-plan."""
    kept = [a for a in json.loads(api("artifacts?name=push-plan&per_page=100"))["artifacts"] if a["workflow_run"]["head_branch"] == branch]
    kept.sort(key=lambda a: a["created_at"], reverse=True)
    number = 0
    if kept and not kept[0]["expired"]:
        with zipfile.ZipFile(io.BytesIO(api(f"artifacts/{kept[0]['id']}/zip"))) as z:
            number = int(json.loads(z.read("plan.json"))["number"]) + 1
    for a in kept[:20]:
        if json.loads(api(f"runs/{a['workflow_run']['id']}"))["conclusion"] == "success":
            return number, a["workflow_run"]["head_sha"]
    return number, ""


def sample() -> int:
    """Writes PLAN: the programs whose own files changed since the last green push, and the part whose turn it is."""
    import affected
    import corpus_test
    branch = os.environ.get("CI_BRANCH", "")
    number, base = last_plans(branch)
    if not base and branch not in RELEASE_BRANCHES:   # (a branch's first: what differs from the newest release branch's last)
        base = next((b for r in reversed(RELEASE_BRANCHES) if (b := last_plans(r)[1])), "")
    changed: list[str] = []
    # (fetched only where it is not there, as on the CI's machines: --depth 1 of a commit that is there would cut this checkout's history at it)
    if base and (subprocess.run(["git", "cat-file", "-e", f"{base}^{{commit}}"], cwd=ROOT, stderr=subprocess.DEVNULL).returncode == 0
                 or subprocess.run(["git", "fetch", "-q", "--depth", "1", "origin", base], cwd=ROOT).returncode == 0):
        paths = affected.changed_paths(base)
        lines = affected.table_lines(base, paths)
        changed = [p.name for p in affected.programs() if "cpp" in p.paths and affected.concerned(p, paths, lines)]
    every = [p[0] for p in corpus_test.PROGRAMS]
    write_plan(number, changed, every[number % PARTS::PARTS])
    print(f"push {number} of {branch}: part {number % PARTS + 1} of {PARTS}; {len(changed)} programs changed since {base[:12] or '(no green push is known)'}: {' '.join(changed)}")
    return 0


def write_plan(number: int, changed: list[str], part: list[str]) -> None:
    PLAN.mkdir(parents=True, exist_ok=True)
    (PLAN / "plan.json").write_text(json.dumps({"number": number, "changed": changed, "part": part}), encoding="utf-8")


def chosen(c: Command) -> list[str]:
    """The programs of a SAMPLE job's command on this push."""
    plan = json.loads((PLAN / "plan.json").read_text(encoding="utf-8"))
    return sorted({*plan["changed"], *(plan["part"] if plan["number"] % c.turn[0] in c.turn[1:] else [])})


def lanes_of(programs: int, part: shard.Shard, parallel: int) -> list[str]:
    """The shards of so few programs that machine [part] runs, [parallel] at once: none is empty, and a machine may have none."""
    n = min(parallel * part.n, programs)
    return [f"{k}/{n}" for k in range(part.k, n + 1, part.n)]


# -- running a job -----------------------------------------------------------------------------

def of_machine(commands: list[Command], part: shard.Shard) -> list[Command]:
    """The commands machine [part] has a hand in: every sharded one and every SAMPLE one, of the others each N-th."""
    others = [c for c in commands if not (c.sharded or c.turn)]
    mine = others[part.k - 1::part.n]
    return [c for c in commands if c.sharded or c.turn or c in mine]


def run(job: Job, part: shard.Shard, repeat: int, parallel: int, carrying: bool) -> int:
    """The commands of [job], [parallel] at once: a sharded one as that many smaller parts of
    [part]. Each one's output is printed whole when it ends."""
    work: list[tuple[str, list[str], dict[str, str]]] = []
    shutil.rmtree(RECORDS, ignore_errors=True)
    RECORDS.mkdir(parents=True)
    # (in a run of the CI: elsewhere nothing is known of what passed)
    by_program = "GH_TOKEN" in os.environ and image() != "" and any("tests/corpus_test.py" in c.argv for c in job.commands) and job.set != SAMPLE
    before, flaky = known_programs(job) if by_program else ({}, set())
    (RECORDS / "passed.json").write_text(json.dumps({k: where for k, where in before.items() if k not in flaky} if carrying else {}), encoding="utf-8")
    for c in of_machine(job.commands, part):
        argv = [sys.executable, *c.argv[1:]]
        # (PYTHONUTF8: what the tests' CPython prints is compared as UTF-8, on Windows too)
        env = {**os.environ, "PYTHONUTF8": "1", **dict(c.env)}
        if c.turn:
            names = chosen(c)
            if not names:
                print(f"nothing to run on this push: {c}", flush=True)
                continue
            file = PLAN / f"programs-{job.commands.index(c)}.txt"
            file.write_text("\n".join(names) + "\n", encoding="utf-8")
            work += [(f"{c} (of {len(names)} programs) --shard {lane}", [*argv, "--programs", str(file), "--shard", lane], env) for lane in lanes_of(len(names), part, parallel)]
        elif c.sharded:
            # part K/N as the parts K/NJ, (K+N)/NJ, (K+2N)/NJ ...
            for s in (shard.Shard(part.k + part.n * i, part.n * parallel) for i in range(parallel)):
                work.append((f"{c} --shard {s.k}/{s.n}", [*argv, "--shard", f"{s.k}/{s.n}"], env))
        else:
            work.append((str(c), argv, env))
    in_actions = os.environ.get("GITHUB_ACTIONS") == "true"
    out_lock = threading.Lock()

    def one(item: tuple[str, list[str], dict[str, str]]) -> tuple[str, int, float]:
        title, argv, env = item
        if by_program and "tests/corpus_test.py" in argv:
            argv = [*argv, "--passed", str(RECORDS / "passed.json"), "--record", str(RECORDS / f"record-{digest([title])}-{n}.json")]
        start = time.monotonic()
        r = subprocess.run(argv, cwd=ROOT, env=env, stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        took = time.monotonic() - start
        if r.returncode != 0:
            said[title] = r.stdout.decode("utf-8", "replace")
        with out_lock:
            verdict = "ok  " if r.returncode == 0 else f"FAIL (exit status {r.returncode})"
            print(f"{'::group::' if in_actions and r.returncode == 0 else ''}{verdict} {title} ({took:.0f} s)", flush=True)
            sys.stdout.buffer.write(r.stdout + (b"" if r.stdout.endswith(b"\n") else b"\n"))
            sys.stdout.buffer.flush()
            if in_actions and r.returncode == 0:
                print("::endgroup::", flush=True)
                for line in re.findall(r"^.*\bSKIPPED, .*$", r.stdout.decode("utf-8", "replace"), re.MULTILINE):
                    print(f"::warning title={job.name}::{line.strip()}", flush=True)
        return title, r.returncode, took

    said: dict[str, str] = {}     # (what a command that failed printed)
    results: dict[str, list[tuple[int, float]]] = {title: [] for title, _, _ in work}
    for n in range(1, repeat + 1):
        # (one round after another: two runs of one command share its build directory)
        if repeat > 1:
            print(f"== run {n} of {repeat}", flush=True)
        with ThreadPoolExecutor(parallel) as pool:
            for title, code, took in pool.map(one, work):
                results[title].append((code, took))
    failed = sum(any(code != 0 for code, _ in rs) for rs in results.values())
    rows = [f"### {job.name} {part.k}/{part.n}", "", "| command | failed runs | time (longest) |", "|---|---|---|"]
    rows += [f"| `{title}` | {sum(code != 0 for code, _ in rs)} of {len(rs)} | {max(t for _, t in rs):.0f} s |" for title, rs in results.items()]
    table = "\n".join(rows)
    print(f"\n{table}\n\n{len(results) - failed} of {len(results)} commands passed", flush=True)
    if "GITHUB_STEP_SUMMARY" in os.environ:
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as f:
            f.write(table + "\n")
    # what this part leaves for later runs
    whole = f"{part_name(job.name, f'{part.k}/{part.n}')}-{key(job, f'{part.k}/{part.n}', image())}" if image() else ""
    steady = repeat >= STEADY and not failed
    records = [json.loads(f.read_text(encoding="utf-8")) for f in RECORDS.glob("record-*.json")]
    bad = {k: name for r in records for k, name in r["failed"].items()}
    good = {k: name for r in records for k, name in r["passed"].items() if k not in bad}
    left = {"passed": f"{'failed' if failed else 'passed'}-{whole}" if whole and job.set != SAMPLE else "", "steady": f"steady-{whole}" if whole and steady else "",
            "programs": f"programs-{job.name}-{programs_key(job, image())}-{part.k}" if good or bad else ""}
    write_outputs(left)
    (RECORDS / "result.json").write_text(json.dumps({"passed": good, "failed": bad, "steady": steady, "minutes": sum(t for rs in results.values() for _, t in rs) / 60 / parallel}), encoding="utf-8")
    REPORTS.mkdir(parents=True, exist_ok=True)
    (REPORTS / f"{job.name}-{part.k}-of-{part.n}.json").write_text(json.dumps({
        "job": job.name, "key": whole, "again": sorted(name for k, name in bad.items() if k in before), "part": f"{part.k}/{part.n}", "minutes": sum(t for rs in results.values() for _, t in rs) / 60 / parallel,
        "failures": [{"command": re.sub(r" --shard \S+", "", title), "runs": sum(code != 0 for code, _ in rs), "of": len(rs), "what": failures(said[title])}
                     for title, rs in results.items() if title in said]}), encoding="utf-8")
    return 1 if failed else 0


# -- one report of a run -------------------------------------------------------------------------

REPORTS = ROOT / "build" / "ci-reports"
RECORDS = ROOT / "build" / "ci-records"
ROW = re.compile(r"^\| ([\w.-]+) \| [\w .+-]+ \| .*(?:DIFFERENT|SANITIZER REPORT|BUILD FAILED|NOT REJECTED|BUILT WITH|LINKED WITHOUT)", re.MULTILINE)
SAID = re.compile(r"^(?:FAIL|ERROR|Error|error:|Traceback|NEW ).*$", re.MULTILINE)


def failures(text: str) -> list[str]:
    """What failed in a command's output: the programs of the corpus's table, else the lines that say so, else its last one."""
    programs = sorted(set(ROW.findall(text)))
    lines = [line[:200] for line in SAID.findall(text)][:20]
    return programs or lines or [line[:200] for line in text.splitlines() if line.strip()][-1:]


def report(directory: Path) -> int:
    """Each thing that failed in a run once, with the jobs it failed in: from the files the jobs left in [directory].
    And what failed though it had passed with the same key: a carried result of it would have been wrong."""
    found: dict[str, set[str]] = defaultdict(set)
    parts = [json.loads(f.read_text(encoding="utf-8")) for f in sorted(directory.rglob("*.json"))]
    for p in parts:
        for f in p["failures"]:
            for what in f["what"]:
                found[what].add(p["job"] + (f" ({f['runs']} of {f['of']} runs)" if f["of"] > 1 else ""))
    rows = [f"{len(parts)} jobs reported, {sum(p['minutes'] for p in parts):.0f} minutes of tests."]
    if found:
        rows += ["", "| what failed | where |", "|---|---|"]
        rows += [f"| {what.replace('|', '/')} | {', '.join(sorted(where))} |" for what, where in sorted(found.items(), key=lambda x: (-len(x[1]), x[0]))]
    again = [f"{name} in {p['job']}" for p in parts for name in p["again"]]
    if "GH_TOKEN" in os.environ:
        again += [f"{p['job']} {p['part']}" for p in parts if p["failures"] and p["key"] and not p["again"] and artifacts(f"passed-{p['key']}")]
    if again:
        rows += ["", f"**Failed, and passed before with the same key** (flaky, or the key misses an input: UNSEEN in ci.py): {', '.join(sorted(again))}"]
    text = "\n".join(rows)
    print(text)
    if "GITHUB_STEP_SUMMARY" in os.environ:
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as out:
            out.write(text + "\n")
    return 0


# -- the times of the corpus's programs ----------------------------------------------------------

def times(run_id: str) -> int:
    """Writes the lines of TIMES for the options the run's jobs had; the others stay."""
    def api(path: str) -> bytes:
        return subprocess.run(["gh", "api", f"repos/{{owner}}/{{repo}}/actions/{path}"], cwd=ROOT, capture_output=True, check=True).stdout

    jobs = []
    for page in range(1, 9):
        found = json.loads(api(f"runs/{run_id}/jobs?per_page=100&page={page}"))["jobs"]
        jobs += [j["id"] for j in found if j["conclusion"] == "success" and j["name"].startswith(("corpus-", "threads-"))]
        if len(found) < 100:
            break
    middling: dict[str, list[float]] = defaultdict(list)
    long: dict[str, dict[str, float]] = defaultdict(dict)
    first: dict[str, dict[str, float]] = defaultdict(dict)
    with ThreadPoolExecutor(8) as pool:
        for log in pool.map(lambda j: api(f"jobs/{j}/logs").decode("utf-8", "replace"), jobs):
            for options, program, seconds, runtime in re.findall(r"^\S+ time: (.*): (\S+) ([0-9.]+)( first)?\r?$", log, re.MULTILINE):
                if program == "*":
                    middling[options].append(float(seconds))
                else:
                    (first if runtime else long)[options][program] = float(seconds)
    if not middling:
        raise SystemExit(f"run {run_id} has no \"time:\" line of corpus_test")
    lines = [line for line in corpus_times().read_text(encoding="utf-8").splitlines() if line.startswith("#") or line.rpartition(": ")[0] not in middling]
    for options in middling:
        usual = statistics.median(middling[options])
        # (the runtime's build, which each part's first program has in its time)
        runtime = max(0.0, statistics.median(first[options].values()) - usual)
        took = {**long[options], **{p: s - runtime for p, s in first[options].items()}}
        lines.append(f"{options}: * {usual:.0f}")
        lines += [f"{options}: {p} {s:.0f}" for p, s in sorted(took.items(), key=lambda x: (-x[1], x[0])) if s >= 4 * usual]
    comments = [line for line in lines if line.startswith("#")]
    corpus_times().write_text("\n".join(comments + sorted((line for line in lines if not line.startswith("#")), key=lambda line: line.rpartition(": ")[0])) + "\n",
                              encoding="utf-8", newline="\n")
    print(f"{corpus_times().relative_to(ROOT)}: {', '.join(sorted(middling))}")
    return 0


def corpus_times() -> Path:
    return ROOT / "tests" / "corpus_times.txt"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="what", required=True)
    sub.add_parser("list")
    sub.add_parser("matrix")
    sub.add_parser("sample")
    sub.add_parser("green")
    t = sub.add_parser("times")
    t.add_argument("run")
    c = sub.add_parser("carry")
    c.add_argument("images", type=Path)
    v = sub.add_parser("verify")
    v.add_argument("image", nargs="+")
    o = sub.add_parser("report")
    o.add_argument("directory", type=Path)
    r = sub.add_parser("run")
    r.add_argument("job")
    shard.add_option(r)
    r.add_argument("--repeat", type=int, default=1, metavar="R", help="run every command R times")
    r.add_argument("--carry", action="store_true", help="leave out the corpus's programs that passed before with the same key")
    r.add_argument("-j", type=int, default=os.cpu_count() or 1, metavar="J", help="commands at once (default: the processors)")
    args = ap.parse_args()
    if args.what == "matrix":
        return matrix()
    if args.what == "green":
        return 0 if green(json.loads(os.environ["NEEDS"])) else 1
    if args.what == "carry":
        return carry(args.images)
    if args.what == "verify":
        return verify(args.image)
    if args.what == "sample":
        return sample()
    if args.what == "report":
        return report(args.directory)
    if args.what == "times":
        return times(args.run)
    if args.what == "list":
        for j in JOBS:
            print(f"{j.name} ({j.set}, {j.tools.os}, {j.machines} machine{'s' if j.machines > 1 else ''})")
            print("".join(f"    {c}\n" for c in j.commands), end="")
        return 0
    job = next((j for j in JOBS if j.name == args.job), None)
    if job is None:
        ap.error(f"no job is named {args.job!r}")
    if args.repeat < 1 or args.j < 1:
        ap.error("--repeat and -j take a count from 1")
    return run(job, args.shard, args.repeat, args.j, args.carry)


if __name__ == "__main__":
    sys.exit(main())
