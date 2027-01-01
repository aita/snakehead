# SPDX-License-Identifier: MIT
"""The corpus, compiled by Snakehead, against CPython (specification 8).

    python tests/corpus_test.py [--cc clang] [--cc clang=PATH] [--cc msvc] [--cc wasm] [--cc gcc[=PATH]] [--snakehead PATH] [--no-modules]
                                [--poison-frames] [--poison-freed] [--store-entry] [--stress [--stress-steps]] [--sanitize thread|address] [--threads] [--all-threads] [--racy] [--gc-mini [BYTES]] [--assert-ranges] [--no-opt] [--release [--require-lld]] [--shard K/N]

Builds every corpus program, tests/cases/* and tests/infer/* (written without hints) with `snakehead build` for each toolchain (default:
clang++ on PATH, the clang 23 install if present, MSVC if found, Emscripten if em++ is on PATH,
its builds run by node) and checks
that its stdout, exit status and the type of an uncaught exception equal
CPython's for the same arguments, and that the report of an uncaught exception on stderr is
CPython's (SPEC.md 4.8), less what 8.1 allows (reports.py: paths, caret lines, library frames,
addresses, the count of a repeated line), where Snakehead builds the files CPython runs
(WINDOWS_STATEMENT_LINES lists CodeView's known differences on Windows).
A clang build adds -Wreserved-identifier -Werror=reserved-identifier (RESERVED_FLAGS): the
generated C++ and the runtime's headers use no identifier C++ reserves; with
-Werror=return-type -Werror=tautological-compare -Werror=unused-value they give no warning of those.
With --gc-mini[=BYTES] every program is built with the mini collector of the microcontrollers
(`--gc mini`: conservative roots, a collection inside an allocation) in a small arena (default
256 KiB, the Pico's 128 KiB for 64-bit pointers), so that it collects many times in each
program; its builds go to their own directories. The arena does not grow (SNAKEHEAD_GC_MINI_NO_GROW:
the program must fit a board's RAM) unless --gc-mini-grow, or for a program of MINI_GROW; --gc-mini-large=BYTES gives it a
large-object arena of BYTES as well (SNAKEHEAD_GC_MINI_LARGE_ARENA). With SNAKEHEAD_GC_MINI_STRESS=N in the
environment, the programs collect before every N-th allocation as well, and with
SNAKEHEAD_GC_MINI_MOVE=1 every collection compacts, poisoning what the blocks leave
(mini.cpp; docs/design/moving_gc.md).
Programs of several modules are in tests/modules: a file, or a package directory, which
CPython runs as `python -m package` from its parent.

CPython 3.14 is the oracle (oracle.py): the test stops, saying so, under any other version.
A program whose first line is `# python: >= 3.14` uses a newer CPython's API (heapq's max-heap
functions); the oracle has it.
A program whose first line is `# env: NAME=VALUE ...` is run, by CPython and built, with those
environment variables (`# env: SNAKEHEAD_MAX_WORKERS=0`: jobs run at their submit, so what they
print comes in the same order each run).

By default every program is built in the header form (a header and a source per module); with
--cxx-modules it is built with C++20 modules (`snakehead build --cxx-modules`). The programs against a host given as
a C++ module (MODULE_HOSTS) must then fail to build with the error that says so, and in the module
form those against a header that includes the runtime's C++ headers (RUNTIME_HEADER_HOSTS) are
built in the header form, with a note, before clang 19, and in the module form from clang 19
(the runtime module attached to the global module), and run as the others. GCC
(`--cc gcc`, not among the defaults) builds only the header form, so it is tested as with
--cxx-modules=off.

With --poison-frames (clang or GCC) every object in its function's frame (snakehead::stack) is built
in storage of ones, default-initialised, instead of zeroed and value-initialised
(SNAKEHEAD_POISON_FRAMES): a member the program reads before it writes it must zero itself, as GCC
(-flifetime-dse) drops the zeroing past a base class's constructor. Its
builds go to their own directories.

With --poison-freed (clang or GCC) the collector fills every cell it frees with a pattern
(SNAKEHEAD_GC_POISON=1), the cells eager freeing gives back included (docs/design/integers.md
section 7): a value read after it was given back prints as garbage or faults. Its builds go to
their own directories.

With --sanitize thread or address (clang or GCC) the runtime and the programs are built with that
sanitizer, and its report fails the program: the threaded programs (--threads: only those) are
tested so, with --stress as well (a stop of every thread and a shared cycle at each safe point).
Programs that import threading are not run with --store-entry (their store entry is always on),
with the mini collector or on WebAssembly, which have no threads.

With --all-threads every program is built as one that imports threading (`snakehead build --threads=always`),
so its module variables' objects are shared, and a store into one that does not publish what it stores is a
fatal error in the next shared cycle: with --stress, at the next safe point. Its operations take their locks as after
a first start(); with --one-thread as well they take none, as before it.

With --store-entry (clang or GCC) the runtime and the programs are built with SNAKEHEAD_GC_STORE_ENTRY
(SPEC.md 5.3 T7's store entry): every store into a shared holder publishes its value, and each
program runs a whole shared cycle at its end, a fatal error if a store passed the entry by
(docs/memory.md). Its builds go to their own directories too.

With --stress (clang or GCC) the programs keep their references in the shadow stack and collect at
every safe point (SPEC.md 10, Snakehead 0.2: SNAKEHEAD_SHADOW_STACK=check, unless the environment
names another mode, and SNAKEHEAD_GC_STRESS, a whole collection at each), with freed cells poisoned
(SNAKEHEAD_GC_POISON=1, in the release profile too), so that a reference no slot keeps reads poison. Locals
declared without a value are filled with a pattern (-ftrivial-auto-var-init), which a slot refuses. Built without the cache,
in their own directories. With --stress-steps as well, each safe point takes one step of a mark in place of a whole collection
(SNAKEHEAD_GC_STRESS_STEPS), and each mark is checked by a whole one: the test of the write barrier, which a whole collection never needs.

With -X assert-ranges every operation the compiler computes as a machine integer because the range
rules (docs/design/integers.md section 2) proved its range is computed as an int and checked
against that range where it runs (snakehead build -X assert-ranges, snakehead::proven): a wrong
proof is a fatal error naming its line. The soundness test of the range rules (C9b).

The programs are built in Snakehead's default profile, dev (no optimisation). With --release they are
built in the release profile (`snakehead build --release`: -O3 with link-time optimisation), whose
fatal errors are reported from optimised code (a traceback's lines are constants the compiler
writes): the lines are checked in both profiles. With --require-lld a
build whose executable was not linked with link-time optimisation fails, so that a release run
tests ThinLTO and not the fallback: the build's record of its options (`<program>.inputs` beside
the executable, "lto true") says so, also when the build found nothing to do and linked nothing
(Snakehead's note "... not found: linking with the platform's linker" is printed only at a link).

With --assert-wrapping the programs are built so with ints of 64 bits that wrap (--int=native), and only the proven
ranges are looked at: their output is CPython's only where no number passes 64 bits.

With --shard K/N only the K-th of N parts of the programs is run (shard.py), in build directories of
the part's own, so that the parts can run at once; without it all are run, in as many parts at once as there are processors (-j). tests/corpus_times.txt names the programs that take much
longer than the others under the same options, so that the parts end together; each run prints its own
(`time:` lines); `python .github/ci/ci.py times RUN` writes the file from a run of the CI.

With --record FILE each build of a program that has a key is written to FILE with whether it passed: the key is a digest of the
program's files, its C++ and options (snakehead build with SNAKEHEAD_GENERATED_KEY) and what CPython is given. With --passed FILE
one whose key is there is not built again. What a key cannot hold (the runtime, the compiler's driver, this test, the tools) is the
caller's to compare: .github/ci/ci.py, which carries results from one run of the CI to another (docs/design/ci.md).
"""
from __future__ import annotations

import argparse
import functools
import hashlib
import json
import math
import os
import platform
import re
import shutil
import signal
import subprocess
import statistics
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from collections.abc import Iterator
from pathlib import Path

import shard
from oracle import compiled_by, require_oracle
from reports import first_difference, has_report, normalize

ROOT = Path(__file__).resolve().parent.parent
# an ordinary class chosen to be held by value with which the program then does not check is the compiler's
# fault (docs/design/value-classes.md); a build falls back to objects
os.environ.setdefault("SNAKEHEAD_VALUE_CLASSES", "check")
BUILD = ROOT / "build" / "corpus"
DISK_KEPT = 10 << 30   # with less left on the disk, an executable that did as CPython goes at once (a later run links it again)

# (name, the file CPython runs, the file Snakehead builds, arguments). A file under a
# directory with a snakehead.toml is built as that project says (host APIs, main).
PROGRAMS = [
    ("aobench", "tests/corpus/aobench.py", "tests/corpus/aobench.py", ["16", "1"]),
    ("paths", "tests/corpus/paths.py", "tests/corpus/paths.py", []),
    # (not in tests/cases: its golden C++ would be that of the fifteen modules it asks)
    ("big_int_arguments", "tests/corpus/big_int_arguments.py", "tests/corpus/big_int_arguments.py", []),
    # (not in tests/cases: its golden C++ would be that of pickle once more)
    ("pickle_classes", "tests/corpus/pickle_classes.py", "tests/corpus/pickle_classes.py", []),
    # (programs over large modules of the standard library, whose C++ is no golden file)
    ("dynamic_module_value", "tests/corpus/dynamic_module_value.py", "tests/corpus/dynamic_module_value.py", []),
    ("dynamic_submodule_value", "tests/corpus/dynamic_submodule_value.py", "tests/corpus/dynamic_submodule_value.py", []),
    ("dynamic_pickle_pickler", "tests/corpus/dynamic_pickle_pickler.py", "tests/corpus/dynamic_pickle_pickler.py", []),
    ("dynamic_argparse_classes", "tests/corpus/dynamic_argparse_classes.py", "tests/corpus/dynamic_argparse_classes.py", []),
    ("dynamic_argparse_given", "tests/corpus/dynamic_argparse_given.py", "tests/corpus/dynamic_argparse_given.py", []),
    ("dynamic_argparse_types", "tests/corpus/dynamic_argparse_types.py", "tests/corpus/dynamic_argparse_types.py", []),
    ("dynamic_argparse_changed", "tests/corpus/dynamic_argparse_changed.py", "tests/corpus/dynamic_argparse_changed.py", []),
    ("std_pickle_dump", "tests/corpus/std_pickle_dump.py", "tests/corpus/std_pickle_dump.py", []),
    ("dynamic_xml_etree", "tests/corpus/dynamic_xml_etree.py", "tests/corpus/dynamic_xml_etree.py", []),
    ("dynamic_xml_etree_parse", "tests/corpus/dynamic_xml_etree_parse.py", "tests/corpus/dynamic_xml_etree_parse.py", []),
    ("dynamic_xml_etree_module", "tests/corpus/dynamic_xml_etree_module.py", "tests/corpus/dynamic_xml_etree_module.py", []),
    ("std_xml_etree", "tests/corpus/std_xml_etree.py", "tests/corpus/std_xml_etree.py", []),
    ("private_names_of_std", "tests/corpus/private_names_of_std.py", "tests/corpus/private_names_of_std.py", []),
    ("own_mark_text", "tests/corpus/own_mark_text.py", "tests/corpus/own_mark_text.py", []),
    ("own_private_names", "tests/corpus/own_private_names.py", "tests/corpus/own_private_names.py", []),
    ("own_private_names_dynamic", "tests/corpus/own_private_names_dynamic.py", "tests/corpus/own_private_names_dynamic.py", []),
    ("own_private_names_threads", "tests/corpus/own_private_names_threads.py", "tests/corpus/own_private_names_threads.py", []),
    ("own_private_places", "tests/corpus/own_private_places.py", "tests/corpus/own_private_places.py", []),
    ("own_private_places_dynamic", "tests/corpus/own_private_places_dynamic.py", "tests/corpus/own_private_places_dynamic.py", []),
    ("stored_names_std", "tests/corpus/stored_names_std.py", "tests/corpus/stored_names_std.py", []),
    ("std_names_by_text", "tests/corpus/std_names_by_text.py", "tests/corpus/std_names_by_text.py", []),
    # (not in tests/cases: its golden C++ would be long lines of nothing else)
    ("large_frames", "tests/corpus/large_frames.py", "tests/corpus/large_frames.py", []),
    ("dunder_raises", "tests/corpus/dunder_raises.py", "tests/corpus/dunder_raises.py", []),
    ("pixels", "tests/corpus/pixels.py", "tests/corpus/pixels.py", ["64", "48"]),
    # rows computed by jobs, each on a thread and a heap of its own (InterpreterPoolExecutor)
    ("mandel_jobs", "tests/corpus/mandel_jobs.py", "tests/corpus/mandel_jobs.py", ["60", "24", "5"]),
    # a host API from a header (tests/hosts/counter)
    ("tally", "tests/hosts/counter/tally.py", "tests/hosts/counter/tally.py", []),
    # host entries leave nothing pending for later script code (tests/hosts/entries)
    ("entries", "tests/hosts/entries/run.py", "tests/hosts/entries/entries.py", []),
    # the collector: garbage on every step, a collection after each (tests/hosts/churn)
    ("churn", "tests/hosts/churn/run.py", "tests/hosts/churn/churn.py", []),
    # a host class's traced links (stubgen's trace function), callbacks, lists and strings across
    # the boundary, under the collector's test mode (tests/hosts/tree)
    ("forest", "tests/hosts/tree/run.py", "tests/hosts/tree/forest.py", []),
    # generators suspended inside try, finally and with regions while the collector runs
    # (tests/hosts/regions)
    ("regions", "tests/hosts/regions/run.py", "tests/hosts/regions/regions.py", []),
    # coroutines as tasks against a mock of the core's scheduler, while the collector runs
    # (tests/hosts/tasks)
    ("tasks", "tests/hosts/tasks/run.py", "tests/hosts/tasks/tasks.py", []),
    # dicts and sets across the boundary both ways, and a host class's methods (tests/hosts/tables)
    ("ledger", "tests/hosts/tables/run.py", "tests/hosts/tables/ledger.py", []),
    # reflective writes moving objects between fields while the collector marks, in its test mode
    # (tests/hosts/reflect_gc: step 1b)
    ("reflect_gc", "tests/hosts/reflect_gc/run.py", "tests/hosts/reflect_gc/reflect_gc.py", []),
    # host fields, constructors as __init__, module variables and a runner owning main (tests/hosts/attrs)
    ("attrs", "tests/hosts/attrs/attrs.py", "tests/hosts/attrs/attrs.py", []),
    # host classes the register VM uses too (tests/vm_test.py): of a module, and of a header with
    # generated descriptors (tests/vm/hosts/gauge)
    ("points", "tests/hosts/attrs/points.py", "tests/hosts/attrs/points.py", []),
    ("optionals", "tests/hosts/attrs/optionals.py", "tests/hosts/attrs/optionals.py", []),
    ("nullable", "tests/hosts/attrs/nullable.py", "tests/hosts/attrs/nullable.py", []),
    ("claimed_ints", "tests/hosts/attrs/claimed_ints.py", "tests/hosts/attrs/claimed_ints.py", []),
    ("meter", "tests/vm/hosts/gauge/meter.py", "tests/vm/hosts/gauge/meter.py", []),
    # host classes as containers: len(), indexes, loops, `in` (tests/hosts/pads)
    ("players", "tests/hosts/pads/players.py", "tests/hosts/pads/players.py", []),
    # host classes with operators: + - * -v, ==, keys, unpacking (tests/hosts/vectors)
    ("motion", "tests/hosts/vectors/motion.py", "tests/hosts/vectors/motion.py", []),
    ("cells", "tests/hosts/vectors/cells.py", "tests/hosts/vectors/cells.py", []),
    # host functions with *args, keyword-only and `T | list[T]` parameters (tests/hosts/controls)
    ("presses", "tests/hosts/controls/presses.py", "tests/hosts/controls/presses.py", []),
    # a host that takes the program's log, and writes to it (tests/hosts/log)
    ("journal", "tests/hosts/log/run.py", "tests/hosts/log/journal.py", []),
    # the worked example of docs/hosts.md, whose host has main() (tests/hosts/arena)
    ("bounce", "tests/hosts/arena/run.py", "tests/hosts/arena/bounce.py", []),
    # hosts that find the script's functions and classes by name (modules in [exports]): of the whole
    # program, and of the modules a list names
    ("troupe", "tests/hosts/troupe/run.py", "tests/hosts/troupe/troupe.py", []),
    ("roster", "tests/hosts/roster/run.py", "tests/hosts/roster/roster.py", []),
    # the same with lists that other threads change meanwhile
    ("shared_presses", "tests/hosts/controls/shared_presses.py", "tests/hosts/controls/shared_presses.py", []),
    # a host whose steps collect the heap that threads share (tests/hosts/shared_frames)
    ("shared_frames", "tests/hosts/shared_frames/run.py", "tests/hosts/shared_frames/shared_frames.py", []),
    # a host that makes no call while a thread of the script's works; threads of the host's own (tests/hosts/waits, own_threads)
    ("waits", "tests/hosts/waits/run.py", "tests/hosts/waits/waits.py", []),
    ("own_threads", "tests/hosts/own_threads/run.py", "tests/hosts/own_threads/own_threads.py", []),
    # one that keeps to its entries, so that shared lists are opened (tests/hosts/enters)
    ("enters", "tests/hosts/enters/run.py", "tests/hosts/enters/enters.py", []),
    # host functions and methods as values (lambdas calling them, SPEC.md 5.2 B19)
    ("host_values", "tests/vm/hosts/gauge/values.py", "tests/vm/hosts/gauge/values.py", []),
    # a host's own driver calling the program's functions (the VM's embedding too: tests/vm/hosts/driven)
    ("driven", "tests/vm/hosts/driven/run.py", "tests/vm/hosts/driven/driven.py", []),
    # a freed object read through a pointer kept against the collector's contract: a build with
    # the runtime's debug checks poisons freed cells (tests/hosts/poison:)
    ("poison", "tests/hosts/poison/run.py", "tests/hosts/poison/poison.py", []),
    # each exception's traceback entries, read by the driver and compared with CPython's
    # traceback module (tests/hosts/tracebacks)
    ("tracebacks", "tests/hosts/tracebacks/run.py", "tests/hosts/tracebacks/tracebacks.py", []),
    # a host raising several classes, an override of a host virtual raising back into the host,
    # which hands the object on (tests/hosts/boundary: SPEC.md 5.2 B4, B5)
    ("boundary", "tests/hosts/boundary/run.py", "tests/hosts/boundary/boundary.py", []),
]

# the report programs (tests/reports): uncaught exceptions whose whole report is compared, built
# in the release profile too (E3)
REPORT_PROGRAMS = {p.stem for p in (ROOT / "tests" / "reports").glob("*.py")}

# the feature programs of the golden C++ (tests/cases), run without arguments
PROGRAMS += [(p.stem, f"tests/cases/{p.name}", f"tests/cases/{p.name}", [])
             for p in sorted((ROOT / "tests" / "cases").glob("*.py"))]
PROGRAMS += [(p.stem, f"tests/reports/{p.name}", f"tests/reports/{p.name}", [])
             for p in sorted((ROOT / "tests" / "reports").glob("*.py"))]

# the register VM's programs of dynamic code, which the C++ path runs too (docs/design/
# microcontroller.md 9.8)
CPP_DYNAMIC = [p.stem for p in sorted((ROOT / "tests" / "vm" / "cases").glob("dynamic_*.py"))]
PROGRAMS += [(f"vm_{n}", f"tests/vm/cases/{n}.py", f"tests/vm/cases/{n}.py", []) for n in CPP_DYNAMIC]
# the programs written without hints, whose hints inference fills (tests/infer_test.py)
PROGRAMS += [(f"infer_{p.stem}", f"tests/infer/{p.name}", f"tests/infer/{p.name}", [])
             for p in sorted((ROOT / "tests" / "infer").glob("*.py"))]

# programs of several modules (SPEC.md 9.5 S1): a first module beside the others, a whole
# package (python -m arcade), and two modules against a host API (snakehead.toml)
PROGRAMS += [
    ("zoo", "tests/modules/zoo/zoo.py", "tests/modules/zoo/zoo.py", []),
    ("samenames", "tests/modules/samenames/samenames.py", "tests/modules/samenames/samenames.py", []),
    ("madelater", "tests/modules/madelater/madelater.py", "tests/modules/madelater/madelater.py", []),
    ("severalbases", "tests/modules/severalbases/severalbases.py", "tests/modules/severalbases/severalbases.py", []),
    ("uncalled", "tests/modules/uncalled/uncalled.py", "tests/modules/uncalled/uncalled.py", []),
    ("genexpat", "tests/modules/genexpat/genexpat.py", "tests/modules/genexpat/genexpat.py", []),
    ("maybeset", "tests/modules/maybeset/maybeset.py", "tests/modules/maybeset/maybeset.py", []),
    ("excshown", "tests/modules/excshown/excshown.py", "tests/modules/excshown/excshown.py", []),
    # hasattr() of a module of the program's, answered when compiling
    ("hasnames", "tests/modules/hasnames/hasnames.py", "tests/modules/hasnames/hasnames.py", []),
    ("hastypes", "tests/modules/hastypes/hastypes.py", "tests/modules/hastypes/hastypes.py", []),
    ("importraise", "tests/modules/importraise/importraise.py", "tests/modules/importraise/importraise.py", []),
    # classes below another module's generic one, keyed by a third module's classes
    ("repos", "tests/modules/repos/repos.py", "tests/modules/repos/repos.py", []),
    ("dynamic_protocol_modules", "tests/modules/dynamic_protocol_modules/dynamic_protocol_modules.py", "tests/modules/dynamic_protocol_modules/dynamic_protocol_modules.py", []),
    ("dynamic_slots_family", "tests/modules/dynamic_slots_family/dynamic_slots_family.py", "tests/modules/dynamic_slots_family/dynamic_slots_family.py", []),
    ("dynamic_type_copies_modules", "tests/modules/dynamic_type_copies/dynamic_type_copies.py", "tests/modules/dynamic_type_copies/dynamic_type_copies.py", []),
    ("dynamic_through_imports", "tests/modules/dynamic_through_imports/dynamic_through_imports.py", "tests/modules/dynamic_through_imports/dynamic_through_imports.py", []),
    ("dynamic_class_lists", "tests/modules/dynamic_class_lists/dynamic_class_lists.py", "tests/modules/dynamic_class_lists/dynamic_class_lists.py", []),
    ("dynbelownames", "tests/modules/dynbelownames/dynbelownames.py", "tests/modules/dynbelownames/dynbelownames.py", []),
    ("dynamic_class_names", "tests/modules/dynamic_class_names/dynamic_class_names.py", "tests/modules/dynamic_class_names/dynamic_class_names.py", []),
    ("dynamic_subclass_hook", "tests/modules/dynamic_subclass_hook/dynamic_subclass_hook.py", "tests/modules/dynamic_subclass_hook/dynamic_subclass_hook.py", []),
    ("dynamic_statistics_ints", "tests/modules/dynamic_statistics_ints/dynamic_statistics_ints.py", "tests/modules/dynamic_statistics_ints/dynamic_statistics_ints.py", []),
    ("dynamic_statistics_floats", "tests/modules/dynamic_statistics_floats/dynamic_statistics_floats.py", "tests/modules/dynamic_statistics_floats/dynamic_statistics_floats.py", []),
    ("dynexit", "tests/modules/dynexit/dynexit.py", "tests/modules/dynexit/dynexit.py", []),
    ("dynshared", "tests/modules/dynshared/dynshared.py", "tests/modules/dynshared/dynshared.py", []),
    ("heldlists", "tests/modules/heldlists/heldlists.py", "tests/modules/heldlists/heldlists.py", []),
    ("ownlists", "tests/modules/ownlists/ownlists.py", "tests/modules/ownlists/ownlists.py", []),
    ("heldkinds", "tests/modules/heldkinds/heldkinds.py", "tests/modules/heldkinds/heldkinds.py", []),
    # and lists of dynamic code that typed code reads, changes and keeps
    ("lentlists", "tests/modules/lentlists/lentlists.py", "tests/modules/lentlists/lentlists.py", []),
    ("lentlists_refusals", "tests/modules/lentlists/refusals.py", "tests/modules/lentlists/refusals.py", []),
    ("lentlists_changes", "tests/modules/lentlists/changes.py", "tests/modules/lentlists/changes.py", []),
    ("givendicts", "tests/modules/givendicts/givendicts.py", "tests/modules/givendicts/givendicts.py", []),
    ("givendicts_keys", "tests/modules/givendicts/givendicts_keys.py", "tests/modules/givendicts/givendicts_keys.py", []),
    ("givendicts_threads", "tests/modules/givendicts/givendicts_threads.py", "tests/modules/givendicts/givendicts_threads.py", []),
    ("givendicts_raises", "tests/modules/givendicts/givendicts_raises.py", "tests/modules/givendicts/givendicts_raises.py", []),
    ("stdliblists", "tests/modules/stdliblists/stdliblists.py", "tests/modules/stdliblists/stdliblists.py", []),
    ("typesonly", "tests/modules/typesonly/typesonly.py", "tests/modules/typesonly/typesonly.py", []),
    # a typed module's Enums in dynamic code (Semantic.Enum_twins)
    ("enum_dynamic", "tests/modules/enum_dynamic/enum_dynamic.py", "tests/modules/enum_dynamic/enum_dynamic.py", []),
    ("marked_enum", "tests/modules/marked_enum/marked_enum.py", "tests/modules/marked_enum/marked_enum.py", []),
    ("enum_crossing", "tests/modules/enum_crossing/enum_crossing.py", "tests/modules/enum_crossing/enum_crossing.py", []),
    # and a dynamic module's IntEnum and StrEnum in typed code
    ("enum_kinds", "tests/modules/enum_kinds/enum_kinds.py", "tests/modules/enum_kinds/enum_kinds.py", []),
    ("enum_imports", "tests/modules/enum_crossing/enum_imports.py", "tests/modules/enum_crossing/enum_imports.py", []),
    # dynamic code of a program with threads sets a typed object's fields that were not set yet
    ("dynunset", "tests/modules/dynunset/dynunset.py", "tests/modules/dynunset/dynunset.py", []),
    # ints past 64 bits where the runtime reads a machine integer (functions called from a list)
    ("intword", "tests/modules/intword/intword.py", "tests/modules/intword/intword.py", []),
    ("lazyimport", "tests/modules/lazyimport/lazyimport.py", "tests/modules/lazyimport/lazyimport.py", []),
    # a module named as a C macro
    ("macromod", "tests/modules/macromod/macromod.py", "tests/modules/macromod/macromod.py", []),
    # default values made of another module's private constants
    ("privateconst", "tests/modules/privateconst/privateconst.py", "tests/modules/privateconst/privateconst.py", []),
    # classes below another module's, declared after its functions are checked
    ("subclassed", "tests/modules/subclassed/main.py", "tests/modules/subclassed/main.py", []),
    # a module beside the program shadows the standard one of that name, but not for the
    # standard modules' own imports, and a sys.py beside it is ignored
    # imports by several threads at once
    ("threads_lazy", "tests/modules/threads_lazy/threads_lazy.py", "tests/modules/threads_lazy/threads_lazy.py", []),
    ("shadow", "tests/modules/shadow/shadow.py", "tests/modules/shadow/shadow.py", []),
    # CPython's built-in/frozen modules (sys, math, time, itertools, abc) are not shadowed by a file
    # beside the program; the standard modules keep their own math too
    ("shadow_math", "tests/modules/shadow_math/main.py", "tests/modules/shadow_math/main.py", []),
    # dynamic code: a module that another one passes on, asked for names it lacks
    ("dynmodname", "tests/modules/dynmodname/app", "tests/modules/dynmodname/app", []),
    ("arcade", "tests/modules/arcade/arcade", "tests/modules/arcade/arcade", []),
    # python -m launch: the package's __init__.py runs before __main__.py, which imports nothing of it
    ("log_names", "tests/modules/log_names/shop", "tests/modules/log_names/shop", []),
    ("log_shown", "tests/modules/log_shown/log_shown.py", "tests/modules/log_shown/log_shown.py", []),
    ("launch", "tests/modules/mainpkg/launch", "tests/modules/mainpkg/launch", []),
    ("report", "tests/hosts/counter/report.py", "tests/hosts/counter/report.py", []),
    # another module's methods in a loop (the release check of COMPILER.md "Build speed", B4b)
    ("vecbench", "tests/modules/vecbench/vecbench.py", "tests/modules/vecbench/vecbench.py", ["1000"]),
    # star imports, imports inside functions, locals named like modules, and a module on
    # paths in [build] of snakehead.toml (tests/modules/shared), which CPython finds on PYTHONPATH
    ("shelf", "tests/modules/shelf/shelf.py", "tests/modules/shelf/shelf.py", []),
    # a program without files (snakehead.toml's files=False)
    ("nofiles", "tests/modules/nofiles/nofiles.py", "tests/modules/nofiles/nofiles.py", []),
    ("nofiles_compressed", "tests/modules/nofiles_compressed/nofiles_compressed.py", "tests/modules/nofiles_compressed/nofiles_compressed.py", []),
    # a first module named main.py (its C++ module is snk_u_main)
    ("entry", "tests/modules/entry/main.py", "tests/modules/entry/main.py", []),
    # a module of the program named time_ beside the standard module time (once both were the C++ module time_)
    ("timeclash", "tests/modules/timeclash/timeclash.py", "tests/modules/timeclash/timeclash.py", []),
    # a module named snakehead_impl, which the runtime's implementation unit is built as
    ("implclash", "tests/modules/implclash/implclash.py", "tests/modules/implclash/implclash.py", []),
    # statistics from stdlib/statistics.py: in a directory of its own, since CPython's statistics
    # imports fractions and numbers, and tests/cases/numbers.py would shadow numbers for a case
    ("std_statistics", "tests/modules/std_statistics/std_statistics.py", "tests/modules/std_statistics/std_statistics.py", []),
    # (decimal imports CPython's numbers, which tests/cases/numbers.py would shadow)
    ("std_decimal", "tests/modules/std_decimal/std_decimal.py",
     "tests/modules/std_decimal/std_decimal.py", []),
    ("divmod_reflected", "tests/modules/divmod_reflected/divmod_reflected.py",
     "tests/modules/divmod_reflected/divmod_reflected.py", []),
    ("dyn_divmod_reflected", "tests/modules/dyn_divmod_reflected/dyn_divmod_reflected.py",
     "tests/modules/dyn_divmod_reflected/dyn_divmod_reflected.py", []),
    ("std_decimal_random", "tests/modules/std_decimal_random/std_decimal_random.py",
     "tests/modules/std_decimal_random/std_decimal_random.py", []),
    ("std_decimal_math", "tests/modules/std_decimal_math/std_decimal_math.py",
     "tests/modules/std_decimal_math/std_decimal_math.py", []),
    ("std_fraction_typed", "tests/modules/std_fraction_typed/std_fraction_typed.py",
     "tests/modules/std_fraction_typed/std_fraction_typed.py", []),
    ("std_argparse", "tests/modules/std_argparse/std_argparse.py",
     "tests/modules/std_argparse/std_argparse.py", []),
    ("std_decimal_ops", "tests/modules/std_decimal_ops/std_decimal_ops.py",
     "tests/modules/std_decimal_ops/std_decimal_ops.py", []),
    ("dynamic_hints_import", "tests/modules/dynamic_hints_import/dynamic_hints_import.py", "tests/modules/dynamic_hints_import/dynamic_hints_import.py", []),
    ("dynamic_module_stores", "tests/modules/dynamic_module_stores/dynamic_module_stores.py", "tests/modules/dynamic_module_stores/dynamic_module_stores.py", []),
    ("import_in_blocks", "tests/modules/import_in_blocks/import_in_blocks.py", "tests/modules/import_in_blocks/import_in_blocks.py", []),
    ("dynamic_protocols_import", "tests/modules/dynamic_protocols_import/dynamic_protocols_import.py", "tests/modules/dynamic_protocols_import/dynamic_protocols_import.py", []),
    ("dynamic_fraction_args", "tests/modules/dynamic_fraction_args/dynamic_fraction_args.py", "tests/modules/dynamic_fraction_args/dynamic_fraction_args.py", []),
    ("std_decimal_large", "tests/modules/std_decimal_large/std_decimal_large.py",
     "tests/modules/std_decimal_large/std_decimal_large.py", []),
    ("std_decimal_threads", "tests/modules/std_decimal_threads/std_decimal_threads.py",
     "tests/modules/std_decimal_threads/std_decimal_threads.py", []),
    ("dict_tables_numbers", "tests/cases/dict_tables.py", "tests/cases/dict_tables.py", ["numbers"]),
    ("dict_tables_texts", "tests/cases/dict_tables.py", "tests/cases/dict_tables.py", ["texts"]),
    ("std_statistics_normal", "tests/modules/std_statistics_normal/std_statistics_normal.py",
     "tests/modules/std_statistics_normal/std_statistics_normal.py", []),
    ("std_datetime_sums", "tests/modules/std_datetime_sums/std_datetime_sums.py", "tests/modules/std_datetime_sums/std_datetime_sums.py", []),
    ("std_statistics_counted", "tests/modules/std_statistics_counted/std_statistics_counted.py",
     "tests/modules/std_statistics_counted/std_statistics_counted.py", []),
    ("std_statistics_spread", "tests/modules/std_statistics_spread/std_statistics_spread.py",
     "tests/modules/std_statistics_spread/std_statistics_spread.py", []),
    ("dynamic_std_functions", "tests/modules/dynamic_std_functions/dynamic_std_functions.py",
     "tests/modules/dynamic_std_functions/dynamic_std_functions.py", []),
    # division and gcd of large integers: in a directory of its own, since CPython's division past
    # its threshold (_pylong) imports decimal, and tests/cases/numbers.py would shadow numbers
    ("int_divide_big", "tests/modules/int_divide_big/int_divide_big.py", "tests/modules/int_divide_big/int_divide_big.py", []),
    # modules named like the C library's dup2, getpid and stdout (namespaces under snk::, not at global scope)
    ("libcnames", "tests/modules/libcnames/libcnames.py", "tests/modules/libcnames/libcnames.py", []),
    # modules named like C++ keywords (default, template, a package delete) and names
    # C++ reserves (a__b, _Up)
    ("reservednames", "tests/modules/reservednames/reservednames.py", "tests/modules/reservednames/reservednames.py", []),
    # class hierarchies across modules: downcasts, type(x), hasattr/getattr/setattr
    ("kinds", "tests/modules/kinds/kinds.py", "tests/modules/kinds/kinds.py", []),
    # reflect.find_type of another module's classes, their methods by name, get_type_hints across modules
    ("finder", "tests/modules/finder/finder.py", "tests/modules/finder/finder.py", []),
    # decorators of another module, and a function another module decorates
    ("decorated", "tests/modules/decorated/decorated.py", "tests/modules/decorated/decorated.py", []),
    # a function on the line of another module's decorator, in a traceback
    ("decorplaces", "tests/modules/decorplaces/decorplaces.py", "tests/modules/decorplaces/decorplaces.py", []),
    # a decorated method that overrides one of another module's class of the same name
    ("methmain", "tests/modules/methmain/methmain.py", "tests/modules/methmain/methmain.py", []),
    # cached functions of another module: called, cache_info(), cache_clear()
    ("cachemain", "tests/modules/cachemain/cachemain.py", "tests/modules/cachemain/cachemain.py", []),
    ("totalmain", "tests/modules/totalmain/totalmain.py", "tests/modules/totalmain/totalmain.py", []),
    ("readmain", "tests/modules/readmain/readmain.py", "tests/modules/readmain/readmain.py", []),
    ("eqdynmain", "tests/modules/eqdynmain/eqdynmain.py", "tests/modules/eqdynmain/eqdynmain.py", []),
    # cached and decorated methods of classes A (method B_c) and A_B (method c)
    ("sepmain", "tests/modules/sepmain/sepmain.py", "tests/modules/sepmain/sepmain.py", []),
    # super().__init__ of another module's base class skipped (item 6)
    ("skipped", "tests/modules/skipped/skipped.py", "tests/modules/skipped/skipped.py", []),
    # recursion across modules through an override, mutual and self recursion (Callgraph)
    ("cycles", "tests/modules/cycles/cycles.py", "tests/modules/cycles/cycles.py", []),
    # module variables, and each module initialised once in CPython's order (a diamond, a
    # module imported only inside a function)
    ("tables", "tests/modules/tables/tables.py", "tests/modules/tables/tables.py", []),
    ("valueplaces", "tests/modules/valueplaces/valueplaces.py", "tests/modules/valueplaces/valueplaces.py", []),
    # module variables in CPython's order: names a class's members hide, a top that raised
    # imported again, a Final of a variable, a variable holding a function, the main guard's
    # call before the statements after it
    ("initorder", "tests/modules/initorder/initorder.py", "tests/modules/initorder/initorder.py", []),
    # a module's call of its own function beside an imported module's function of the same
    # name taking the same class (C++ argument-dependent lookup found both)
    ("adl", "tests/modules/adl/main.py", "tests/modules/adl/main.py", []),
    # a union of another module's classes, printed in both modules
    ("unionmod", "tests/modules/unionmod/main.py", "tests/modules/unionmod/main.py", []),
    ("genericoverloads", "tests/modules/genericoverloads/main.py", "tests/modules/genericoverloads/main.py", []),
    ("default_of_variable", "tests/modules/default_of_variable/default_of_variable.py", "tests/modules/default_of_variable/default_of_variable.py", []),
    ("boundimport", "tests/modules/boundimport/boundimport.py", "tests/modules/boundimport/boundimport.py", []),
    ("unionalias", "tests/modules/unionalias/main.py", "tests/modules/unionalias/main.py", []),
    # statements at the top: loops, tuple and augmented assignments, if, try, with, and a main
    # guard with more than a call of main
    ("toplevel", "tests/modules/toplevel/toplevel.py", "tests/modules/toplevel/toplevel.py", []),
    # `global` in functions, methods, a generator and a nested function; `from m import x` of a
    # variable m rebinds copies it at import time
    ("globals", "tests/modules/globals/globals.py", "tests/modules/globals/globals.py", []),
    ("tryimport", "tests/modules/tryimport/tryimport.py", "tests/modules/tryimport/tryimport.py", []),
    ("defaults", "tests/modules/defaults/defaults.py", "tests/modules/defaults/defaults.py", []),
    ("dyntyped", "tests/modules/dyntyped/dyntyped.py", "tests/modules/dyntyped/dyntyped.py", []),
    # typed functions, methods and generators of every kind of signature called by dynamic code, by name and as values
    ("dynsigs", "tests/modules/dynsigs/dynsigs.py", "tests/modules/dynsigs/dynsigs.py", []),
    ("dynextras", "tests/modules/dynextras/dynextras.py", "tests/modules/dynextras/dynextras.py", []),
    ("dynkept", "tests/modules/dynkept/dynkept.py", "tests/modules/dynkept/dynkept.py", []),
    ("dynhanded", "tests/modules/dynkept/handed.py", "tests/modules/dynkept/handed.py", []),
    ("dynunions", "tests/modules/dynunions/dynunions.py", "tests/modules/dynunions/dynunions.py", []),
    ("dyntuple", "tests/modules/dyntuple/dyntuple.py", "tests/modules/dyntuple/dyntuple.py", []),
    # typed NamedTuples of values only, held and read by dynamic code
    # typed lists as dynamic code reaches them: a change is seen by typed code or refused
    ("dynlists", "tests/modules/dynlists/dynlists.py", "tests/modules/dynlists/dynlists.py", []),
    ("dynlists_tuples", "tests/modules/dynlists/dynlists_tuples.py", "tests/modules/dynlists/dynlists_tuples.py", []),
    ("dynvalues", "tests/modules/dynvalues/dynvalues.py", "tests/modules/dynvalues/dynvalues.py", []),
    ("dynvalueclasses", "tests/modules/dynvalues/dynvalueclasses.py", "tests/modules/dynvalues/dynvalueclasses.py", []),
    ("dynvalues_threads", "tests/modules/dynvalues/dynvalues_threads.py", "tests/modules/dynvalues/dynvalues_threads.py", []),
    # a class with methods that give iterators of dicts, beside a dynamic module
    ("dyniters", "tests/modules/dyniters/dyniters.py", "tests/modules/dyniters/dyniters.py", []),
    ("dynfrozen", "tests/modules/dynfrozen/dynfrozen.py", "tests/modules/dynfrozen/dynfrozen.py", []),
    ("dyneq", "tests/modules/dyneq/dyneq.py", "tests/modules/dyneq/dyneq.py", []),
    ("dynprop", "tests/modules/dynprop/dynprop.py", "tests/modules/dynprop/dynprop.py", []),
    # methods without hints that override a typed module's
    ("dynoverride", "tests/modules/dynoverride/dynoverride.py", "tests/modules/dynoverride/dynoverride.py", []),
    # abstract methods and ones that only raise: a call gives what the others of the family give
    ("dynabstract", "tests/modules/dynabstract/abstract.py", "tests/modules/dynabstract/abstract.py", []),
    # a dict[str, None], an ordered set, of typed code and of dynamic code
    ("dynnone", "tests/modules/dynnone/dynnone.py", "tests/modules/dynnone/dynnone.py", []),
    ("dynhost", "tests/modules/dynhost/dynhost.py", "tests/modules/dynhost/dynhost.py", []),
    ("dynstructs", "tests/modules/dynstructs/dynstructs.py", "tests/modules/dynstructs/dynstructs.py", []),
    ("dynpatched", "tests/modules/dynpatched/dynpatched.py", "tests/modules/dynpatched/dynpatched.py", []),
    ("dynearly", "tests/modules/dynearly/dynearly.py", "tests/modules/dynearly/dynearly.py", []),
    ("dynstored", "tests/modules/dynstored/dynstored.py", "tests/modules/dynstored/dynstored.py", []),
    ("dynown", "tests/modules/dynown/dynown.py", "tests/modules/dynown/dynown.py", []),
    ("dynownattrs", "tests/modules/dynownattrs/dynownattrs.py", "tests/modules/dynownattrs/dynownattrs.py", []),
    ("dynowncalls", "tests/modules/dynowncalls/dynowncalls.py", "tests/modules/dynowncalls/dynowncalls.py", []),
    ("dyncomputed", "tests/modules/dyncomputed/dyncomputed.py", "tests/modules/dyncomputed/dyncomputed.py", []),
    # methods that give None alone, overridden with a value in another module, and in the same one
    ("dynnone", "tests/modules/dynnone/dynnone.py", "tests/modules/dynnone/dynnone.py", []),
    ("dynnone_one", "tests/modules/dynnone/dynnone_one.py", "tests/modules/dynnone/dynnone_one.py", []),
    ("dynnone_typed", "tests/modules/dynnone/dynnone_typed.py", "tests/modules/dynnone/dynnone_typed.py", []),
    # constants that calls pass to functions without hints, for struct's formats and getattr()'s names
    ("dynconstargs", "tests/modules/dynconstargs/constargs.py", "tests/modules/dynconstargs/constargs.py", []),
    ("dynconstvalue", "tests/modules/dynconstargs/constvalue.py", "tests/modules/dynconstargs/constvalue.py", []),
    ("dynbaseinit", "tests/modules/dynbaseinit/dynbaseinit.py", "tests/modules/dynbaseinit/dynbaseinit.py", []),
    ("dynnesteddict", "tests/modules/dynnesteddict/dynnesteddict.py", "tests/modules/dynnesteddict/dynnesteddict.py", []),
    ("dyntyped_refusals", "tests/modules/dyntyped/refusals.py", "tests/modules/dyntyped/refusals.py", []),
    ("dyntop", "tests/modules/dyntop/dyntop.py", "tests/modules/dyntop/dyntop.py", []),
    # an item of another module's tuple, in a module that names no tuple of its own
    ("tupleitem", "tests/modules/tupleitem/tupleitem.py", "tests/modules/tupleitem/tupleitem.py", []),
    ("dynconst", "tests/modules/dynconst/dynconst.py", "tests/modules/dynconst/dynconst.py", []),
    # names bound by := at a module's top, read and rebound across modules
    ("walrus", "tests/modules/walrus/walrus.py", "tests/modules/walrus/walrus.py", []),
    # __name__ in each module and m.__name__ (python -m names), a package's __init__.py
    # importing its own submodule (from . import inner), and names.kin's submodule importing
    # its sibling while the package is still loading (from . import b, import names.kin.b)
    ("names", "tests/modules/names/names", "tests/modules/names/names", []),
    # `from typing import TYPE_CHECKING` and `if TYPE_CHECKING:`: a's import of shapes (and of
    # b, which imports a) is for types only, so it does not run and is no run-time cycle
    ("typechecking", "tests/modules/typechecking/tcheck_main.py", "tests/modules/typechecking/tcheck_main.py", []),
    # a constrained generic class's combinations used from another module: MSVC's module form
    # linked none of their explicit specialisations
    ("constrained", "tests/modules/constrained/constrained.py", "tests/modules/constrained/constrained.py", []),
    # class methods inherited from another module's class, whose cls(...) makes this module's classes
    ("classlevel", "tests/modules/classlevel/classlevel.py", "tests/modules/classlevel/classlevel.py", []),
    # classes deriving from another module's generic classes
    ("genericbase", "tests/modules/genericbase/genericbase.py", "tests/modules/genericbase/genericbase.py", []),
    ("std_decimal_rational", "tests/modules/std_decimal_rational/std_decimal_rational.py", "tests/modules/std_decimal_rational/std_decimal_rational.py", []),
    ("dynamic_statistics", "tests/modules/dynamic_statistics/dynamic_statistics.py", "tests/modules/dynamic_statistics/dynamic_statistics.py", []),
    ("dynamic_statistics_kept", "tests/modules/dynamic_statistics_kept/dynamic_statistics_kept.py", "tests/modules/dynamic_statistics_kept/dynamic_statistics_kept.py", []),
    ("dynamic_statistics_means", "tests/modules/dynamic_statistics_means/dynamic_statistics_means.py", "tests/modules/dynamic_statistics_means/dynamic_statistics_means.py", []),
    ("dynamic_short_ways", "tests/modules/dynamic_short_ways/dynamic_short_ways.py", "tests/modules/dynamic_short_ways/dynamic_short_ways.py", []),
    ("spent_texts", "tests/modules/spent_texts/spent_texts.py", "tests/modules/spent_texts/spent_texts.py", []),
    ("bytearray_slices", "tests/modules/bytearray_slices/bytearray_slices.py", "tests/modules/bytearray_slices/bytearray_slices.py", []),
    ("std_shlex_split", "tests/modules/std_shlex_split/std_shlex_split.py", "tests/modules/std_shlex_split/std_shlex_split.py", []),
    ("opt_spread", "tests/modules/opt_spread/opt_spread.py", "tests/modules/opt_spread/opt_spread.py", []),
    ("opt_spread_own", "tests/modules/opt_spread_own/opt_spread_own.py", "tests/modules/opt_spread_own/opt_spread_own.py", []),
    ("int_counter_divided", "tests/modules/int_counter_divided/int_counter_divided.py", "tests/modules/int_counter_divided/int_counter_divided.py", []),
    ("dynamic_deque_reversed", "tests/modules/dynamic_deque_reversed/dynamic_deque_reversed.py", "tests/modules/dynamic_deque_reversed/dynamic_deque_reversed.py", []),
    ("dynamic_enum_members", "tests/modules/dynamic_enum_members/dynamic_enum_members.py", "tests/modules/dynamic_enum_members/dynamic_enum_members.py", []),
    ("std_graphlib_random", "tests/modules/std_graphlib_random/std_graphlib_random.py", "tests/modules/std_graphlib_random/std_graphlib_random.py", []),
    ("std_itertools_stops", "tests/modules/std_itertools_stops/std_itertools_stops.py", "tests/modules/std_itertools_stops/std_itertools_stops.py", []),
    ("dynamic_std_operators", "tests/modules/dynamic_std_operators/dynamic_std_operators.py", "tests/modules/dynamic_std_operators/dynamic_std_operators.py", []),
    ("dynamic_issubclass", "tests/modules/dynamic_issubclass/dynamic_issubclass.py", "tests/modules/dynamic_issubclass/dynamic_issubclass.py", []),
    ("std_decimal_rational_dynamic", "tests/modules/std_decimal_rational_dynamic/std_decimal_rational_dynamic.py", "tests/modules/std_decimal_rational_dynamic/std_decimal_rational_dynamic.py", []),
    ("typestmt", "tests/modules/typestmt/typestmt.py", "tests/modules/typestmt/typestmt.py", []),
    ("numdecimal", "tests/modules/numdecimal/numdecimal.py", "tests/modules/numdecimal/numdecimal.py", []),
    ("std_decimal_eq_other", "tests/modules/std_decimal_eq_other/std_decimal_eq_other.py", "tests/modules/std_decimal_eq_other/std_decimal_eq_other.py", []),
    ("std_decimal_eq_dynamic", "tests/modules/std_decimal_eq_dynamic/std_decimal_eq_dynamic.py", "tests/modules/std_decimal_eq_dynamic/std_decimal_eq_dynamic.py", []),
    ("numeric_decimal", "tests/modules/numeric_decimal/numeric_decimal.py", "tests/modules/numeric_decimal/numeric_decimal.py", []),
    ("numeric_fraction", "tests/modules/numeric_fraction/numeric_fraction.py", "tests/modules/numeric_fraction/numeric_fraction.py", []),
    # class constants another module's subclasses give other values, read in the base's methods
    ("classconsts", "tests/modules/classconsts/classconsts.py", "tests/modules/classconsts/classconsts.py", []),
    ("classattrs", "tests/modules/classattrs/classattrs.py", "tests/modules/classattrs/classattrs.py", []),
    ("threadpool", "tests/modules/threadpool/threadpool.py", "tests/modules/threadpool/threadpool.py", []),
    ("innerclasses", "tests/modules/innerclasses/innerclasses.py", "tests/modules/innerclasses/innerclasses.py", []),
    ("selfmodules", "tests/modules/selfmodules/selfmodules.py", "tests/modules/selfmodules/selfmodules.py", []),
    ("ownnames", "tests/modules/ownnames/ownnames.py", "tests/modules/ownnames/ownnames.py", []),
    ("typeis", "tests/modules/typeis/typeis.py", "tests/modules/typeis/typeis.py", []),
    ("genericprotocols", "tests/modules/genericprotocols/genericprotocols.py", "tests/modules/genericprotocols/genericprotocols.py", []),
]

# import cycles (PR 4b: one C++ unit per cycle, its modules initialised in CPython's order):
# two modules at their tops, classes and constants across a cycle, a package's modules, a cycle
# closed inside a function, a re-export, a module importing itself, inference, three modules,
# a package's __init__.py in a cycle, and code reading later names the reads analysis must accept
PROGRAMS += [(f"cycle_{d}", f"tests/cycles/{d}/{p}", f"tests/cycles/{d}/{p}", [])
             for d, p in [("plain", "plain.py"), ("classes", "classes.py"), ("cyclepkg", "cyclepkg"), ("fncycle", "fncycle.py"),
                          ("rex", "rex.py"), ("selfimp", "selfimp.py"), ("infer", "infer.py"), ("three", "three.py"),
                          ("initpkg", "initpkg.py"), ("ownlate", "ownlate.py"), ("applyok", "applyok.py"),
                          ("method", "method.py"), ("methodfrom", "methodfrom.py"), ("submodules", "submodules.py")]]
# reads of a module still initialising, checked where they run (PR 4c): CPython's errors where
# a name is not bound yet (a read at a top, through a call, a callback or a subclass's method),
# caught in a package's modules, a variable copied by `from m import x` (D6), one assigned inside
# an if before the import, a cycle entered by an import inside a function, a variable set through
# `global` by another module's call, a copy made by an import inside a generator, and a read from
# another module while only the read module is still initialising
PROGRAMS += [(f"cycle_{d}", f"tests/cycles/{d}/{d}.py", f"tests/cycles/{d}/{d}.py", [])
             for d in ("early", "classread", "earlycall", "callback", "virtual", "pkgcycle", "copied", "flagok", "dynamic",
                       "globalset", "fncopy", "solo", "threeway", "paramdefault")]
# a cycle that only the C++ has: a method's copy for a class of a module that imports its own
PROGRAMS += [("cycle_copiedbox", "tests/cycles/copiedbox/copiedbox.py", "tests/cycles/copiedbox/copiedbox.py", [])]
# an exception raised in a generic function (inline in the cycle's unit) of each module of a cycle:
# the traceback's line comes from that module's section of the unit's source map
PROGRAMS += [(f"cycle_faults_{w}", "tests/cycles/faults/faults.py", "tests/cycles/faults/faults.py", [w]) for w in ("a", "b")]

# programs whose host API is a C++ module (__cpp_module__), which the header form cannot build
MODULE_HOSTS = {"reentry", "entries", "churn", "forest", "tasks", "ledger", "attrs", "points", "optionals", "nullable", "claimed_ints", "boundary"}
MODULE_HOST_ERROR = "needs its host API as a header (__cpp_header__)"
# the programs against a host header that includes the runtime's C++ headers (its classes derive
# snakehead::Object): the module form imports the runtime as a module, so the build falls back to
# the header form, with a note, and runs them as any other
RUNTIME_HEADER_HOSTS = {"meter", "host_values", "players", "motion", "cells", "presses", "shared_presses", "bounce", "troupe"}
RUNTIME_HEADER_HOST_NOTE = "so the program is built in the header form"
# those of them whose host has main() (runner=): in the header form with clang 19 and 20 too
RUNTIME_HEADER_RUNNERS = {"bounce", "troupe"}


@functools.cache
def clang_major(cc: str) -> int:
    """The major version of a --cc clang[=PATH] toolchain, 0 for another: with clang 19 and 20 the
    runtime module is attached to the global module, and RUNTIME_HEADER_HOSTS build in the
    module form, with no note (docs/hosts.md)."""
    if cc.split("=")[0] != "clang":
        return 0
    exe = cc.split("=", 1)[1] if "=" in cc else (shutil.which("clang++") or "clang++")
    try:
        first = subprocess.run([exe, "--version"], capture_output=True, text=True).stdout.splitlines()[0]
    except (OSError, IndexError):
        return 0
    m = re.search(r"version (\d+)", first)
    return int(m.group(1)) if m else 0

# more directories CPython needs on PYTHONPATH for a program (paths in [build] of snakehead.toml for Snakehead)
SEARCH_PATHS = {"shelf": ["tests/modules/shared"]}

CLANG23 = Path(os.environ.get("LOCALAPPDATA", ""), "Programs", "llvm-23.1.6", "LLVM", "bin", "clang++.exe")


def exception_type(stderr: str) -> str:
    lines = [ln for ln in stderr.strip().splitlines() if ln and not ln.startswith(" ")]
    if not any(ln.startswith("Traceback") for ln in lines):
        return ""
    return lines[-1].split(":")[0]


def fault_line(stderr: str, root: Path) -> tuple[str, int] | None:
    """The file (relative to [root], the program's directory) and line of the innermost
    traceback frame in the program's own files (not a host's CPython twin, a .py beside its
    .pyi: Snakehead reports a host's fault at its call). CPython names a file by its whole path,
    Snakehead by its path from the program's directory."""
    found = None
    for m in re.finditer(r'File "([^"]*)", line (\d+)', stderr):
        path = Path(m.group(1))
        full = path if path.is_absolute() else root / path
        if (full.is_file() and full.resolve().is_relative_to(root.resolve())
                and not full.with_suffix(".pyi").exists()):
            found = (full.resolve().relative_to(root.resolve()).as_posix(), int(m.group(2)))
    return found


def replace_innermost_source(report: str, py_report: str) -> str:
    """The innermost frame's source line as CPython prints it: CodeView names the statement's
    first line for an operand split onto a continuation line."""
    def parts(text: str) -> tuple[list[str], int] | None:
        lines = text.split("\n")
        at = None
        for i, line in enumerate(lines):
            if line.startswith('  File "'):
                at = i
        return None if at is None else (lines, at)
    ours, theirs = parts(report), parts(py_report)
    if ours is None or theirs is None:
        return report
    lines, i = ours
    py_lines, j = theirs
    if i + 1 < len(lines) and j + 1 < len(py_lines):
        lines[i + 1] = py_lines[j + 1]
    return "\n".join(lines)


# Programs whose threads CPython itself lets change what they are to change as one operation (list.remove() with a class's __eq__ lets go of
# its lock between the comparison and the removal): CPython runs them with no turn taken from a thread that computes
ONE_TURN = {"threads_remove_equal"}
ONE_TURN_RUN = "import runpy, sys; sys.setswitchinterval(1000); sys.argv = sys.argv[1:]; runpy.run_path(sys.argv[0], run_name='__main__')"


def python_command(py_file: str) -> tuple[list[str], Path, Path]:
    """How CPython runs a program, in which directory, and the program's directory: a
    package directory runs as `python -m package` from its parent."""
    path = ROOT / py_file
    if path.is_dir():
        return [sys.executable, "-m", path.name], path.parent, path.parent
    return [sys.executable, str(path)], ROOT, path.parent


def needs_python(py_file: str) -> tuple[int, int] | None:
    """The CPython a program's first line asks for (`# python: >= 3.14`), or None."""
    path = ROOT / py_file
    if path.is_dir():
        return None
    with open(path, encoding="utf-8") as f:
        m = re.match(r"# python: >= (\d+)\.(\d+)$", f.readline().rstrip("\n"))
    return (int(m.group(1)), int(m.group(2))) if m else None


# (what the text of a program says that is built with --threads=racy too)
RACY_MARK = "also built with --threads=racy"


def uses_threads(py_file: str) -> bool:
    """Whether a program imports threading, or what stands on it: a pool of threads, queue."""
    path = ROOT / py_file
    files = [path] if path.is_file() else sorted(path.rglob("*.py"))
    return any(re.search(r"^\s*(import (?:threading|queue)\b|from (?:threading|queue) import|from concurrent\.futures import .*ThreadPoolExecutor)", f.read_text(encoding="utf-8"), re.M) for f in files)


def threaded(program: tuple[str, str, str, list[str]]) -> bool:
    """Whether a program imports threading: of a host's, whose oracle is another file, the script."""
    return uses_threads(program[1]) or uses_threads(program[2])


def program_env(py_file: str) -> dict[str, str]:
    """The environment variables a program's first line sets (`# env: NAME=VALUE ...`)."""
    path = ROOT / py_file
    if path.is_dir():
        return {}
    with open(path, encoding="utf-8") as f:
        m = re.match(r"# env: (.+)$", f.readline().rstrip("\n"))
    return dict(item.split("=", 1) for item in m.group(1).split()) if m else {}


# CPython finds the support package (`from snakehead import noalloc`) in python/
# (the seed of the hashes of strs, 0 or --hash-seed's, in main(): both sides draw a random one otherwise)
PY_ENV = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat")}


def run(cmd: list[str], env: dict[str, str] | None = None, cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    # (bytes that are not UTF-8, which a program that reads freed memory may print, show as
    # replacement characters in the comparison instead of stopping the test)
    return subprocess.run(cmd, capture_output=True, text=True, errors="replace", env=env, cwd=cwd)


LIMIT = 600   # seconds for one run of a program: past it, it hangs (main: more under --stress, where log_limits takes seven minutes)


def run_program(cmd: list[str], env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, errors="replace", env=env)
    try:
        out, err = p.communicate(timeout=LIMIT)
    except subprocess.TimeoutExpired:
        p.kill()
        out, err = p.communicate()
        print(f"HANGS: {' '.join(cmd)}: stopped after {LIMIT} s, having printed:\n{out[-2000:]}\n{err[-2000:]}", flush=True)
        err += f"\nstopped after {LIMIT} s\n"
    return subprocess.CompletedProcess(cmd, p.returncode, out, err)


def linked_with_lto(exe: str) -> bool:
    """Whether the build of EXE used link-time optimisation: its options as `<program>.inputs`
    beside it records them (the line "opt profile release lto true lld ...")."""
    inputs = Path(exe).with_suffix(".inputs")
    if not inputs.exists():
        return False
    return any(line.startswith("opt profile ") and " lto true " in line + " "
               for line in inputs.read_text(encoding="utf-8").splitlines())


# Known line differences on Windows: CodeView debug information (MSVC, and clang there) maps an
# operand split onto a continuation line back to its statement's first line (COMPILER.md
# "Continuation lines in the source map"). The program's innermost frame then names the line
# given here (its number, or its source text under CPython's number) instead of CPython's; any
# other line, or a difference in another frame, is still a difference.
WINDOWS_STATEMENT_LINES: dict[str, int] = {"fault_continuation_line": 7, "fault_continuation_arg": 16}
# The same where the program prints the line itself, last on each line of its output: the operand's line, and
# its statement's, which CodeView may give for it
WINDOWS_STATEMENT_OUTPUT: dict[str, dict[int, int]] = {"lines_of_operations": {9: 8, 13: 12, 17: 16, 20: 19, 23: 22, 26: 25, 30: 29, 33: 32, 37: 36, 40: 39}}


# CPython's own C code, as its builds for arm64 are compiled, multiplies and adds in one step, rounded once (docs/differences.md): what these
# programs print there, by line, as (Snakehead's text, CPython's). Snakehead's is what both print on x86-64.
FUSED_IN_CPYTHON: dict[str, dict[int, tuple[str, str]]] = {
    "math_log_bigint": {
        10: ("711.49879373516 1026.475781320195 309.0 365.6380506985759 776.4989527722064", "711.4987937351601 1026.475781320195 309.0 365.63805069857597 776.4989527722065"),
        11: ("2302.585092994045 3321.9280948873625 1000.0 1183.2946624549381 2512.9415947320595", "2302.5850929940457 3321.9280948873625 1000.0 1183.2946624549384 2512.94159473206"),
    },
    "std_math_gamma": {
        2: ("1.5 0.886226925452758 -0.12078223763524543", "1.5 0.8862269254527578 -0.12078223763524543"),
        3: ("2.5 1.3293403881791372 0.2846828704729196", "2.5 1.329340388179137 0.2846828704729196"),
        4: ("5.0 24.0 3.178053830347945", "5.0 24.0 3.1780538303479444"),
        11: ("170.2 1.1918411166366692e+305 702.4639526315309", "170.2 1.1918411166366692e+305 702.4639526315308"),
        14: ("-1.5 2.3632718012073544 0.8600470153764812", "-1.5 2.363271801207355 0.8600470153764812"),
        16: ("-100.1 -6.869505399212015e-158 -361.88135258370903", "-100.1 -6.869505399212015e-158 -361.881352583709"),
        18: ("-190.25 -0.0 -810.2987367053183", "-190.25 -0.0 -810.2987367053182"),
        24: ("0.1 9.513507698668732 2.2527126517342055", "0.1 9.51350769866873 2.2527126517342055"),
        25: ("2.0000001 1.0000000422784376 4.227843697357514e-08", "2.0000001 1.0000000422784376 4.227843690323499e-08"),
        26: ("370000.0 math range error 4373860.073619166", "370000.0 math range error 4373860.073619167"),
        27: ("1000000000000000.0 math range error 3.353877639491067e+16", "1000000000000000.0 math range error 3.3538776394910668e+16"),
    },
    "std_statistics_normal": {
        4: ("[89.88265374705878, 100.0, 110.11734625294122]", "[89.88265374705877, 100.0, 110.11734625294123]"),
    },
    "vm_dynamic_compat_builtins": {
        1: ("log big 2302.585092994045", "log big 2302.5850929940457"),
        5: ("logA big 2302.585092994045", "logA big 2302.5850929940457"),
    },
}


# ... on Windows, where CPython asks the system's C library and a program has one linked in (docs/differences.md)
WINDOWS_LAST_DIGITS: dict[str, dict[int, tuple[str, str]]] = {
    "vm_dynamic_std_numbers": {16: ("0.8413447460685429", "0.8413447460685428")},
}
# ... and where a line has many values, by line: those that differ, by their place between the "; "
FUSED_VALUES_IN_CPYTHON: dict[str, dict[int, list[tuple[int, str, str]]]] = {
    "std_cmath": {
        35: [(5, "(0.26878933424118456-2.0009283853833404j)", "(0.2687893342411846-2.0009283853833404j)")],
        36: [(5, "(-0.26878933424118456-2.0009283853833404j)", "(-0.2687893342411846-2.0009283853833404j)")],
        37: [(2, "(0.3494390628572133+0.9261330313501823j)", "(0.34943906285721327+0.9261330313501823j)"), (3, "(0.3494390628572133-0.9261330313501823j)", "(0.34943906285721327-0.9261330313501823j)"), (12, "(0.0007037289545762147-7.259116870949315j)", "(0.0007037289545762146-7.259116870949315j)")],
        45: [(12, "(-0.7853979157796553-7.605689718377165j)", "(-0.7853979157796552-7.605689718377165j)")],
        51: [(4, "(0.9261330313501823+0.3494390628572133j)", "(0.9261330313501823+0.34943906285721327j)")],
        52: [(4, "(-0.9261330313501823+0.3494390628572133j)", "(-0.9261330313501823+0.34943906285721327j)")],
        54: [(2, "(-2.0009283853833404+0.26878933424118456j)", "(-2.0009283853833404+0.2687893342411846j)"), (3, "(-2.0009283853833404-0.26878933424118456j)", "(-2.0009283853833404-0.2687893342411846j)")],
        61: [(4, "(-7.259116870949315+0.0007037289545762147j)", "(-7.259116870949315+0.0007037289545762146j)"), (12, "(-7.605689718377165-0.7853979157796553j)", "(-7.605689718377165-0.7853979157796552j)")],
        237: [(2, "(-0.1955970633934354+0.842986085086952j)", "(-0.19559706339343538+0.8429860850869519j)"), (3, "(-0.1955970633934354-0.842986085086952j)", "(-0.19559706339343538-0.8429860850869519j)")],
        243: [(12, "(0.842986085086952-0.1955970633934354j)", "(0.8429860850869519-0.19559706339343538j)")],
        244: [(12, "(-0.842986085086952-0.1955970633934354j)", "(-0.8429860850869519-0.19559706339343538j)")],
    },
}
# (the C library's tan() and tanh() of macOS are others than Linux's: of these lines what is there in place of the above, and none where it is the same)
FUSED_VALUES_ON_MACOS: dict[str, dict[int, list[tuple[int, str, str]]]] = {
    "std_cmath": {
        237: [],
        227: [(2, "(0.2717525853195118+1.0839233273386946j)", "(0.2717525853195118+1.0839233273386943j)"), (3, "(0.2717525853195118-1.0839233273386946j)", "(0.2717525853195118-1.0839233273386943j)")],
        228: [(2, "(-0.2717525853195118+1.0839233273386946j)", "(-0.2717525853195118+1.0839233273386943j)"), (3, "(-0.2717525853195118-1.0839233273386946j)", "(-0.2717525853195118-1.0839233273386943j)")],
        232: [(2, "(-0.1857553989752327+0.8335580973023864j)", "(-0.1857553989752327+0.8335580973023861j)"), (3, "(-0.1857553989752327-0.8335580973023864j)", "(-0.1857553989752327-0.8335580973023861j)"), (4, "(-0.3791059869481058+0.5512345821481116j)", "(-0.3791059869481058+0.5512345821481115j)"), (5, "(-0.0014724430744067368-0.998925544198949j)", "(-0.0014724430744067368-0.9989255441989487j)")],
        233: [(2, "(0.1857553989752327+0.8335580973023864j)", "(0.1857553989752327+0.8335580973023861j)"), (3, "(0.1857553989752327-0.8335580973023864j)", "(0.1857553989752327-0.8335580973023861j)"), (4, "(0.3791059869481058+0.5512345821481116j)", "(0.3791059869481058+0.5512345821481115j)"), (5, "(0.0014724430744067368-0.998925544198949j)", "(0.0014724430744067368-0.9989255441989487j)")],
        243: [(2, "(1.0839233273386946+0.2717525853195118j)", "(1.0839233273386943+0.2717525853195118j)"), (3, "(1.0839233273386946-0.2717525853195118j)", "(1.0839233273386943-0.2717525853195118j)"), (7, "(0.8335580973023864-0.1857553989752327j)", "(0.8335580973023861-0.1857553989752327j)"), (8, "(0.8335580973023864+0.1857553989752327j)", "(0.8335580973023861+0.1857553989752327j)")],
        244: [(2, "(-1.0839233273386946+0.2717525853195118j)", "(-1.0839233273386943+0.2717525853195118j)"), (3, "(-1.0839233273386946-0.2717525853195118j)", "(-1.0839233273386943-0.2717525853195118j)"), (7, "(-0.8335580973023864-0.1857553989752327j)", "(-0.8335580973023861-0.1857553989752327j)"), (8, "(-0.8335580973023864+0.1857553989752327j)", "(-0.8335580973023861+0.1857553989752327j)")],
        245: [(7, "(0.5512345821481116-0.3791059869481058j)", "(0.5512345821481115-0.3791059869481058j)"), (8, "(0.5512345821481116+0.3791059869481058j)", "(0.5512345821481115+0.3791059869481058j)")],
        246: [(7, "(-0.998925544198949-0.0014724430744067368j)", "(-0.9989255441989487-0.0014724430744067368j)"), (8, "(-0.998925544198949+0.0014724430744067368j)", "(-0.9989255441989487+0.0014724430744067368j)")],
    },
}


def fused_output_known(program: str, out: str, py_out: str) -> bool:
    """Whether the output is CPython's but for these lines, each as it is written here, on arm64 or on Windows."""
    arm64 = platform.machine() in ("aarch64", "arm64")
    pinned = FUSED_IN_CPYTHON.get(program, {}) if arm64 else WINDOWS_LAST_DIGITS.get(program, {}) if sys.platform == "win32" else {}
    values = FUSED_VALUES_IN_CPYTHON.get(program, {}) if arm64 else {}
    if sys.platform == "darwin":
        values = {**values, **FUSED_VALUES_ON_MACOS.get(program, {})}
    if not pinned and not values:
        return False
    lines, py_lines = out.split("\n"), py_out.split("\n")

    def known(i: int, a: str, b: str) -> bool:
        if i in values:
            parts, py_parts = a.split("; "), b.split("; ")
            different = [(j, x.split()[-1], y.split()[-1]) for j, (x, y) in enumerate(zip(parts, py_parts)) if x != y]
            return len(parts) == len(py_parts) and different == values[i]
        return (a, b) == pinned.get(i, (a, a))

    return len(lines) == len(py_lines) and all(known(i, a, b) for i, (a, b) in enumerate(zip(lines, py_lines), 1))


def statement_output_known(program: str, out: str, py_out: str) -> bool:
    """Whether the output is CPython's but for statements' lines CodeView gives."""
    first = WINDOWS_STATEMENT_OUTPUT.get(program)
    if first is None or sys.platform != "win32":
        return False

    def same(a: str, b: str) -> bool:
        if a == b:
            return True
        (a_text, _, a_line), (b_text, _, b_line) = a.rpartition(" "), b.rpartition(" ")
        return a_text == b_text and b_line.isdigit() and str(first.get(int(b_line))) == a_line

    lines, py_lines = out.split("\n"), py_out.split("\n")
    return len(lines) == len(py_lines) and all(same(a, b) for a, b in zip(lines, py_lines))


def innermost_source(report: str) -> str | None:
    """The source line printed under the report's innermost frame."""
    lines = report.split("\n")
    at = None
    for i, line in enumerate(lines):
        if line.startswith('  File "'):
            at = i
    return lines[at + 1].strip() if at is not None and at + 1 < len(lines) else None


def statement_line_known(program: str, py_file: str, line: tuple[str, int], py_line: tuple[str, int],
                         report: str) -> bool:
    """Whether the innermost frame shows CodeView's statement line recorded for [program]
    (WINDOWS_STATEMENT_LINES), by number or by its source text, for CPython's later line of
    the same statement."""
    recorded = WINDOWS_STATEMENT_LINES.get(program)
    if recorded is None or line[0] != py_line[0] or py_line[1] <= recorded:
        return False
    if line[1] == recorded:
        return True
    source = (ROOT / py_file).read_text(encoding="utf-8").splitlines()
    return (line[1] == py_line[1] and recorded <= len(source)
            and innermost_source(report) == source[recorded - 1].strip())

# Known differences in an exception's message (its last line): the program's report is otherwise
# CPython's. The reason is in the table.
KNOWN_MESSAGES: dict[str, str] = {
    # a field narrowed by `is not None` that a call set to None: the runtime's check names no
    # attribute (core.hpp's not_none)
    "union_features": "the message names no attribute (not_none)",
}


# tests/modules/lentlists/changes.py, up to its last line
LENT_CHANGES = (
    "0 changed [1, 2, 3, 1]\n"
    "1 changed [5, 2, 3]\n"
    "2 changed [7, 7, 7]\n"
    "3 changed [1, 2]\n"
    "4 changed [1, 2, 3, 1]\n"
    "5 changed [1, 2, 3, 1, 2, 3]\n"
    "6 changed []\n"
    "7 changed [1, 1, 2, 3]\n"
    "8 changed [2, 3]\n"
    "9 changed [2, 3]\n"
    "10 changed [2, 3]\n"
    "11 changed [3, 2, 1]\n"
    "12 changed [1, 2, 3, 4]\n"
    "13 changed [1, 2, 3, 1]\n"
    "14 changed [1, 2, 3]\n"
)

# The same with the mini collector in a small arena alone (--gc-mini): what the program prints there, and CPython's
KNOWN_MINI_STDOUT: dict[str, tuple[str, str]] = {
    # gc.disable() holds until the memory is all taken: then it collects, as the program would end otherwise (docs/differences.md)
    "gc_module": (
        "True True\n1249975000 True\nFalse\nFalse 4950\nTrue 1249975000\nValueError: invalid generation\nValueError: invalid generation\n"
        "held: False\nasked for: True\non again: True\n",
        "True True\n1249975000 True\nFalse\nFalse 4950\nTrue 1249975000\nValueError: invalid generation\nValueError: invalid generation\n"
        "held: True\nasked for: True\non again: True\n",
    ),
}

# Known stdout differences (SPEC.md 8.1 item 1): the compiled program prints the tuple's first
# string and CPython its second, both checked exactly, where the order of a generator's close
# differs. The case's docstring says why.
KNOWN_STDOUT: dict[str, tuple[str, str]] = {
    # a generator a named variable still holds is closed at the program's end, not when the
    # function holding the variable returns, so "closed" comes after the module's last statement
    "generator_scope_exit": ("after loop\nmodule end\nclosed\n", "after loop\nclosed\nmodule end\n"),
    # a dict that typed code took as a dict[str, Any] takes str keys only (docs/differences.md)
    "givendicts_keys": (
        "this dict takes str keys only, not int: typed code holds it as a dict[str, Any] (give typed code dict(...) of it)\n"
        "this dict takes str keys only, not int: typed code holds it as a dict[str, Any] (give typed code dict(...) of it)\n"
        "this dict takes str keys only, not int: typed code holds it as a dict[str, Any] (give typed code dict(...) of it)\n"
        "this dict takes str keys only, not int: typed code holds it as a dict[str, Any] (give typed code dict(...) of it)\n"
        "True False None 1\nrefused\nrefused\nrefused\nrefused\n{'a': 1, 2: 3}\n",
        "changed\nchanged\nchanged\nTrue False None 2\ntaken\ntaken\ntaken\ntaken\n"
        "{'a': 1, 2: 3, 'x': 1, 'list': [1], 'pair': 1, 'maybe': 1}\n",
    ),
    # a list that typed code holds or changes a copy of takes no change from dynamic code (docs/differences.md)
    "lentlists_changes": (LENT_CHANGES + "refused: 15\n", LENT_CHANGES + "refused: 0\n"),
    "lentlists_refusals": (
        "append typed code holds a copy of this list, list[int], which a change would not reach (give the variable that hint, or give typed code list(...) of it)\n"
        "store\n"
        "slice\n"
        "del\n"
        "+=\n"
        "*=\n"
        "not changed\n"
        "not changed\n"
        "not changed\n"
        "not changed\n"
        "not changed\n"
        "not changed\n"
        "not changed\n"
        "no True\n"
        "6 1 [2, 1, 2, 1, 2] [1, 1, 1, 2, 2, 2] [1, 2, 1, 2, 1, 2, 1] 1 3 [1, 2, 1, 2, 1, 2] [1, 2, 1, 2, 1, 2]\n"
        "clear\n"
        "no no no\n"
        "[1, 2, 1, 2, 1, 2, 3, 4]\n"
        "read and changed typed code reads a copy of this list, list[int], at the moment (give the variable that hint, or give typed code list(...) of it)\n"
        "twice a list that typed code changes is given to it twice, as list[int] (give one of them list(...) of it)\n"
        "an int for a float typed code changes this list, which it takes as list[float]: it would change a copy (give the variable that hint, or give typed code list(...) of it)\n"
        "by a name of any type typed code changes this list, which it takes as list[int]: it would change a copy (give the variable that hint, or give typed code list(...) of it)\n"
        "[3, 1, 2, 5]\n"
        "a kept row done\n"
        "changed after typed code holds a copy of this list, list[int], which a change would not reach (give the variable that hint, or give typed code list(...) of it)\n"
        "[]\n"
        "3\n",
        "append done\n"
        "changed\n"
        "changed\n"
        "changed\n"
        "changed\n"
        "changed\n"
        "changed\n"
        "changed\n"
        "grown True\n"
        "13 2 [2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1] [1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2] [2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1] 0 4 [2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1] [2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1]\n"
        "put\n"
        "[3, 4]\n"
        "read and changed done\n"
        "twice done\n"
        "an int for a float done\n"
        "None\n"
        "by a name of any type done\n"
        "[1, 1, 1, 2, 2, 3, 3, 5]\n"
        "a kept row done\n"
        "changed after done\n"
        "[]\n"
        "3\n"),
    # a typed list that dynamic code changes takes no value of another type (docs/differences.md)
    "dyntyped_refusals": (
        "[3, 2, 1] True 3\n"
        "[3, 2, 1] True 3\n"
        "[5, 2] True 2\n"
        "[4, 2] True 2\n"
        "[2] True 1\n"
        "[2] True 1\n"
        "[3, 2, 4] True 3\n"
        "[3, 2, 4] True 3\n"
        "[2, 3] True 2\n"
        "[3, 2] True 2\n"
        "[3, 2, 9] True\n"
        "a list[int] takes no str (typed code holds the list, whose hint gives its items' type)\n"
        "[3, 2] [(0, 0)] [[0]]\n"
        "a list[int] takes no NoneType (typed code holds the list, whose hint gives its items' type)\n"
        "[3, 2] [(0, 0)] [[0]]\n"
        "a list[int] takes no str (typed code holds the list, whose hint gives its items' type)\n"
        "[3, 2] [(0, 0)] [[0]]\n"
        "a list[int] takes no float (typed code holds the list, whose hint gives its items' type)\n"
        "[3, 2] [(0, 0)] [[0]]\n"
        "a list[int] takes no list (typed code holds the list, whose hint gives its items' type)\n"
        "[3, 2] [(0, 0)] [[0]]\n"
        "a list[tuple[int, int]] takes no tuple (typed code holds the list, whose hint gives its items' type)\n"
        "[3, 2] [(0, 0)] [[0]]\n"
        "a list[int] takes no str (typed code holds the list, whose hint gives its items' type)\n"
        "[3, 2] [(0, 0)] [[0]]\n"
        "a list[list[int]] takes no list (typed code holds the list, whose hint gives its items' type)\n"
        "[3, 2] [(0, 0)] [[0]]\n"
        "8\n",
        "[3, 2, 1] True 3\n"
        "[3, 2, 1] True 3\n"
        "[5, 2] True 2\n"
        "[4, 2] True 2\n"
        "[2] True 1\n"
        "[2] True 1\n"
        "[3, 2, 4] True 3\n"
        "[3, 2, 4] True 3\n"
        "[2, 3] True 2\n"
        "[3, 2] True 2\n"
        "[3, 2, 9] True\n"
        "0\n",
    ),
    # None and other values that a hint does not have, by dynamic code into what typed code holds (docs/differences.md)
    "dyn_typed_none": (
        "many ((1, 2), {'k': (1, 2)})\n"
        "many of a list refused\n"
        "many of another refused\n"
        "many in a list, of a list refused\n"
        "member of an IntEnum refused\n"
        "member in a list refused\n"
        "given with a bool refused\n"
        "d refused\n"
        "d update refused\n"
        "d update kw refused\n"
        "d ior refused\n"
        "d setdefault refused\n"
        "d setdefault alone refused\n"
        "d setitem refused\n"
        "key refused\n"
        "list item refused\n"
        "list append refused\n"
        "list in dict refused\n"
        "list to dict refused\n"
        "none for list refused\n"
        "tuple to dict refused\n"
        "none for tuple refused\n"
        "dict in dict refused\n"
        "dict to dict refused\n"
        "none for dict refused\n"
        "field refused\n"
        "field dict refused\n"
        "field list refused\n"
        "field tuple refused\n"
        "none for field dict refused\n"
        "o none (None, 'none', True, None)\n"
        "o animal ('x', 'x', 'x', 0)\n"
        "o wrong refused\n"
        "o update (None, 'u', None)\n"
        "o setdefault (None, None, 3)\n"
        "t ((None, 2), 'none', (None, 2))\n"
        "t animal (2, 't')\n"
        "oo ('oo', 'oo', {'k': None}, 'none')\n"
        "oo wrong refused\n"
        "i (3, 4, None, -1)\n"
        "i bool (True, 2)\n"
        "i wrong refused\n"
        "i wrong update refused\n"
        "i wrong update kw refused\n"
        "i wrong ior refused\n"
        "i wrong setdefault refused\n"
        "i float refused\n"
        "s ('abc', 3, None, -1)\n"
        "s wrong refused\n"
        "di wrong refused\n"
        "di wrong str refused\n"
        "di wrong none refused\n"
        "di wrong list refused\n"
        "di ({'k': 6}, 7)\n"
        "given o as d refused\n"
        "kept o as d refused\n"
        "given d as o 1\n"
        "kept d as o refused\n"
        "kept d as o, read refused\n"
        "given ol as l refused\n"
        "kept ol as l refused\n"
        "kept plain (None, 'none')\n"
        "kept same (None, 'none')\n"
        "text (\"{'k': None}\", \"{'k': (None, 1)}\", True)\n",
        "many ((1, 2), {'k': (1, 2)})\n"
        "many of a list [1]\n"
        "many of another ('s',)\n"
        "many in a list, of a list [1]\n"
        "member of an IntEnum 3\n"
        "member in a list 3\n"
        "given with a bool {'a': True}\n"
        "d refused\n"
        "d update refused\n"
        "d update kw refused\n"
        "d ior refused\n"
        "d setdefault refused\n"
        "d setdefault alone refused\n"
        "d setitem refused\n"
        "key (1, 2)\n"
        "list item refused\n"
        "list append (None, 2)\n"
        "list in dict refused\n"
        "list to dict refused\n"
        "none for list refused\n"
        "tuple to dict refused\n"
        "none for tuple refused\n"
        "dict in dict refused\n"
        "dict to dict refused\n"
        "none for dict refused\n"
        "field refused\n"
        "field dict refused\n"
        "field list refused\n"
        "field tuple refused\n"
        "none for field dict refused\n"
        "o none (None, 'none', True, None)\n"
        "o animal ('x', 'x', 'x', 0)\n"
        "o wrong 1\n"
        "o update (None, 'u', None)\n"
        "o setdefault (None, None, 3)\n"
        "t ((None, 2), 'none', (None, 2))\n"
        "t animal (2, 't')\n"
        "oo ('oo', 'oo', {'k': None}, 'none')\n"
        "oo wrong {'k': 's'}\n"
        "i (3, 4, None, -1)\n"
        "i bool (True, 2)\n"
        "i wrong x\n"
        "i wrong update None\n"
        "i wrong update kw None\n"
        "i wrong ior None\n"
        "i wrong setdefault x\n"
        "i float 1.5\n"
        "s ('abc', 3, None, -1)\n"
        "s wrong 1\n"
        "di wrong 5\n"
        "di wrong str s\n"
        "di wrong none None\n"
        "di wrong list [1]\n"
        "di ({'k': 6}, 7)\n"
        "given o as d refused\n"
        "kept o as d refused\n"
        "given d as o 1\n"
        "kept d as o (None, None)\n"
        "kept d as o, read refused\n"
        "given ol as l refused\n"
        "kept ol as l refused\n"
        "kept plain (None, 'none')\n"
        "kept same (None, 'none')\n"
        "text (\"{'k': None}\", \"{'k': (None, 1)}\", True)\n",
    ),
    "dyn_typed_none_sets": (
        "add refused\n"
        "update refused\n"
        "ior refused\n"
        "field refused\n",
        "add 2\n"
        "update 2\n"
        "ior 2\n"
        "field 1\n",
    ),
    # two nans made apart are one item where their bits are, as in PyPy (SPEC.md 4.3 row 8a)
    "nan_tuples_by_value": (
        "[(1.0, 2), (nan, 1), (0.5, 3), (nan, 0)]\n"
        "[(1.0, 2), (nan, 1), (0.5, 3), (nan, 0)]\n"
        "[(1.0, 2), (nan, 1), (0.5, 3), (nan, 0)]\n"
        "(0.5, 3) (1.0, 2)\n"
        "(nan, 0) (0.5, 3)\n"
        "(nan, 2) (1.0, 1)\n"
        "True False True True False\n"
        "False False True True False\n"
        "True True True True 1\n"
        "True True\n",
        "[(1.0, 2), (nan, 1), (0.5, 3), (nan, 0)]\n"
        "[(1.0, 2), (nan, 1), (0.5, 3), (nan, 0)]\n"
        "[(1.0, 2), (nan, 1), (0.5, 3), (nan, 0)]\n"
        "(0.5, 3) (1.0, 2)\n"
        "(nan, 0) (0.5, 3)\n"
        "(nan, 2) (1.0, 1)\n"
        "True False True True False\n"
        "False False False False False\n"
        "False True False True 0\n"
        "False True\n",
    ),
}

COMPLEX_LOOPS = ("21.416666666666668\n(17.416666666666668+3.3333333333333335j)\nnan\nnan\n"
                 "zero to a negative power None [('<module>', 20), ('total', 10)]\n")

# The same on WebAssembly only (SPEC.md 8.1 item 3): the recursion limit there is 200, a depth
# V8's default JavaScript stack holds (4.3), so a program that prints the depth it reached
# prints another number. Each side starts with its pinned text; the rest of the two is the same.
KNOWN_WASM_STDOUT: dict[str, tuple[str, str]] = {
    # l L n N and P are 4 bytes on a 32-bit machine (CPython's native sizes are its machine's)
    "std_struct": ("'' [1, 1, 1, 1, 1, 2, 2, 4, 4, 4, 4, 8, 8, 2, 4, 8, 1, 1, 4, 4, 4]\n[2, 2, 2, 2, 2, 4, 4, 8, 8, 8, 8, 16, 16, 4, 8, 16, 2, 2, 8, 8, 8]\n[4, 4, 4, 4, 4, 8, 8, 16, 16, 16, 16, 32, 32, 8, 16, 32, 4, 4, 16, 16, 16]\n'@' [1, 1, 1, 1, 1, 2, 2, 4, 4, 4, 4, 8, 8, 2, 4, 8, 1, 1, 4, 4, 4]\n[2, 2, 2, 2, 2, 4, 4, 8, 8, 8, 8, 16, 16, 4, 8, 16, 2, 2, 8, 8, 8]\n[4, 4, 4, 4, 4, 8, 8, 16, 16, 16, 16, 32, 32, 8, 16, 32, 4, 4, 16, 16, 16]\n",
                   "'' [1, 1, 1, 1, 1, 2, 2, 4, 4, 8, 8, 8, 8, 2, 4, 8, 1, 1, 8, 8, 8]\n[2, 2, 2, 2, 2, 4, 4, 8, 8, 16, 16, 16, 16, 4, 8, 16, 2, 2, 16, 16, 16]\n[4, 4, 4, 4, 4, 8, 8, 16, 16, 32, 32, 32, 32, 8, 16, 32, 4, 4, 32, 32, 32]\n'@' [1, 1, 1, 1, 1, 2, 2, 4, 4, 8, 8, 8, 8, 2, 4, 8, 1, 1, 8, 8, 8]\n[2, 2, 2, 2, 2, 4, 4, 8, 8, 16, 16, 16, 16, 4, 8, 16, 2, 2, 16, 16, 16]\n[4, 4, 4, 4, 4, 8, 8, 16, 16, 32, 32, 32, 32, 8, 16, 32, 4, 4, 32, 32, 32]\n"),
    "exception_text_deep": ("10 135 1\n235 225\n150 1815 1\n150 rec\n400 4815 1\n400 rec\n900 rec\n1300 rec\n",
                            "10 135 1\n235 225\n150 1815 1\n3315 3305\n400 4815 1\n8815 8805\n900 10815 1\n13215 13205\n1300 15615 1\n13215 13205\n"),
    "recursion_caught": ("caught at 196\nagain at 196 RecursionError\n", "caught at 996\nagain at 996 RecursionError\n"),
    "recursion_limit": ("200\n", "1000\n"),
    "recursion_leaf": ("[True, True, True, True, True, True, True] False\n25000000 maximum recursion depth exceeded\nIndexError list assignment index out of range\nTrue True True\ntext shown 3 text\n0\n",
                       "[True, True, True, True, True, True, True] True\n25000000 maximum recursion depth exceeded\nIndexError list assignment index out of range\nTrue True True\ntext shown 3 text\n800\n"),
    # (musl's text of ERANGE)
    "vm_dynamic_complex_loops": (COMPLEX_LOOPS + "(34, 'Result not representable') None\n", COMPLEX_LOOPS + "(34, 'Numerical result out of range') None\n"),
    # (musl's pow(), whose last digit is another where it has no fused multiply-add)
    **dict.fromkeys(("float_pow_last_digit", "dynamic_pow_last_digit"),
                    ("1.69e+22 1.69e+22 1.69e+22 1.69e+22 1.69e+22 1.69e+22\n",
                     "1.6900000000000001e+22 1.6900000000000001e+22 1.69e+22 1.6900000000000001e+22 1.6900000000000001e+22 1.6900000000000001e+22\n")),
    # a limit past 200 changes nothing there
    "recursion_limit_deep": ("past the default\npast what this target holds\n",
                             "past the default\n550725 True False 1\n34603\n551775\n"),
}


# A NUL written to the terminal ends the line there: Emscripten's own output does that (libtty.js).
KNOWN_WASM_STDERR: dict[str, tuple[str, str]] = {
    "uncaught_nul": ("ValueError: a\nz\n", "ValueError: a\x00z\n"),
}

# Programs that MSVC's module form does not build, and why
MSVC_MODULES_NOT_BUILT: dict[str, str] = {
    "protocol_two_ways": "cl fails on its own module's operator+ of two lists in a function template (C2028, C1907)",
}


# The programs whose recursion goes past that limit on purpose, deeper than 200 and not as deep
# as 1000: on WebAssembly they end with RecursionError (its exception and report are the known
# difference; their stdout and exit status are still compared).
KNOWN_WASM_DEPTH = {"functools_cache_depth", "rep_deep_leg"}


# (the functions of musl, whose last digits are others: the same text but for those)
WASM_LAST_DIGITS = {"std_cmath", "vm_dynamic_math_objects"}


def known_wasm_stdout(program: str, out: str, cpython_out: str) -> bool:
    """Whether [out] differs from [cpython_out] only by KNOWN_WASM_STDOUT's text for [program]."""
    if program in WASM_LAST_DIGITS:
        number = r"\d+\.?\d*(?:e[+-]?\d+)?"
        return (re.sub(number, "#", out) == re.sub(number, "#", cpython_out)
                and all(math.isclose(float(x), float(y), rel_tol=1e-14) for x, y in zip(re.findall(number, out), re.findall(number, cpython_out))))
    pinned = KNOWN_WASM_STDOUT.get(program)
    return (pinned is not None and out.startswith(pinned[0]) and cpython_out.startswith(pinned[1])
            and out[len(pinned[0]):] == cpython_out[len(pinned[1]):])


def without_message(report: str, exc: str | None) -> str:
    """[report] less its exception's last line (KNOWN_MESSAGES)."""
    return "\n".join(l for l in report.splitlines() if not (exc and l.startswith(exc + ":")))


def default_toolchains() -> list[str]:
    out = []
    if shutil.which("clang++"):
        out.append("clang")
    if CLANG23.exists():
        out.append(f"clang={CLANG23}")
    vswhere = Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"),
                   "Microsoft Visual Studio", "Installer", "vswhere.exe")
    if vswhere.exists():
        out.append("msvc")
    if shutil.which("em++"):
        out.append("wasm")
    return out


# clang builds fail on an identifier C++ reserves ([lex.name]: "__" anywhere, an underscore and a
# capital at the start) in the generated code and the runtime's headers (system headers
# are not warned about); and on the warnings of generated code that reached users: a
# function end the C++ compiler thinks reachable, a tautological comparison
# --gc-mini's default arena: the Pico's 128 KiB, doubled for 64-bit pointers
MINI_ARENA = 256 << 10

# Programs that --stress does not run, and why
STRESS_NOT_RUN: dict[str, str] = {
    "dynamic_pickle_objects": "containers of thousands of items, as vm_dynamic_pickle_batches; dynamic_pickle_plain has small ones",
    "dynamic_pickle_plain_sizes": "containers of thousands of items, as vm_dynamic_pickle_batches; dynamic_pickle_plain has small ones",
    "set_of_objects_hashes": "it checks its own time, with 50,000 objects live at every collection",
    "vm_dynamic_pickle_batches": "containers of thousands of items, marked at every collection: more than ten minutes",
    "identity_numbers": "its 60,000 objects, marked at every collection, take more than ten minutes",
    "released_int_slots": "tens of thousands of objects made between collections of its own: more than ten minutes",
    "suspended_at_end": "a hundred thousand objects live at every collection: more than ten minutes",
}

# ... and with --stress-steps
STEPS_NOT_RUN = {
    "std_sqlite3": "a mark is always under way, and keeps a dropped cursor, and its lock, past the collection that the blocked call makes (docs/differences.md)",
}

# Programs that are not run on Windows, and why
WINDOWS_NOT_RUN = {
    "dynamic_equal_raises": "CPython ends there without a message, hashing a tuple 80,000 deep: its stack is smaller",
    "mmap_unix": "mmap has no flags=, prot= or madvise() there",
}

# Programs that are not run on WebAssembly, and why
WASM_NOT_RUN = {
    "mmap_two_maps": "a map of a file is a copy of it there (docs/differences.md)",
}

# Programs that start child processes, which Snakehead does not on Windows and WebAssembly yet (some_systems.py
# runs there: `import subprocess` itself is the ImportError)
CHILDREN = {"std_subprocess", "std_subprocess_types", "std_subprocess_failed", "std_subprocess_timeout", "dynamic_paths_files", "threads_children", "os_putenv"}
# (ssl without threads: a program for WebAssembly has no OpenSSL)
NEEDS_OPENSSL = {"std_ssl_typed"}

# Programs that --all-threads does not run, and why
ALL_THREADS_NOT_RUN = {
    name: "its @noraise function reads a module variable twice, which another thread may set between (an error with threads)"
    for name in ("global_narrowed_noraise", "global_narrowed_silent")
} | {"relations_claims": "its @noraise functions read lists another thread may change (an error with threads)",
     "identity_numbers": "its 60,000 objects, marked at every safe point, take a quarter of an hour"}

# The programs whose output is that of the runtime's debug checks: a release build of them is asked to
# keep those (--debug-checks)
DEBUG_CHECK_PROGRAMS = {"poison"}
# Under --gc-mini: the host tests of the precise collector's own contract, not run
MINI_NOT_RUN = {
    "released_int_slots": "it holds more objects than the arena",
    "set_operators_sizes": "its sets of 308 elements, two and their results at once, need more than the arena in one piece",
    "dynamic_set_operators_sizes": "its sets of 307 elements, as set_operators_sizes's",
    # reads an object through a raw pointer with no root: the mini collector's scan finds the
    # pointer on the stack and keeps the object
    "poison": "reads a freed object through a pointer with no root",
    # counts the collections of collect_step(), paced by the precise collector
    "reflect_gc": "counts the precise collector's collections",
    # dropped(): a leftover word of the stack keeps a dropped cursor, and its lock, past the collection that the
    # blocked call makes (docs/differences.md, the sqlite3 cursor dropped in the middle of its rows)
    "std_sqlite3": "a dropped cursor may hold its lock longer than CPython's (docs/differences.md)",
}
# Under --gc-mini: the programs whose live data does not fit the default arena, with the arena
# they need ("gc-mini: N bytes asked for" on stderr is then a known end, and any other program's
# is a failure)
MINI_ARENA_NEEDS = {
    "jobs_many": 512 << 10,         # 59 grids of strs held at once: 360 KiB live
    # the dev build's fuzz() has a 53 KB frame whose stale slots pin blocks all over the arena,
    # so even a compaction leaves no 4 KiB block (its release build runs in 256 KiB)
    "vm_dynamic_sets": 384 << 10,
    # churn(5000) holds 2500 distinct big ints (2**100 + i) and the list of 5000 at once; the
    # dev build runs out of 256 KiB (its release build fits)
    "int_big": 384 << 10,
    # numbers of up to 60,000 bits, their products and quotients live at once, and the blocks
    # they leave too small for the next: out of 1 MiB with 745 KiB live (the shadow stack on
    # or off; a large-object arena out of the same 1 MiB does not help). --gc-mini-grow runs
    # it, as it runs the others here
    "int_divide_big": 2 << 20,
    "dynamic_equal_raises": 4 << 20,   # a tuple nested 80,000 deep
}

# Under --gc-mini: the programs that run out of the default arena ("gc-mini: N bytes asked for") and are not listed
# above with the arena they need: they are built with arenas that grow (as --gc-mini-grow builds every program), so
# that what they print is still compared
MINI_GROW = {
    "bytes_literals", "compressed_unclosed", "dataclass_key_object_field", "default_text_raises",
    "dict_changed_in_eq", "dict_tables", "dict_tables_numbers", "dict_tables_texts", "dyn_compressed_files", "dynamic_exit", "dynamic_set_changed_by_eq",
    "exception_text_deep", "functools_cache_full", "identity_numbers", "int_huge_positions", "io_binary", "io_held",
    "io_in_scope", "io_large", "io_memoryview", "io_mixed", "io_pieces", "io_text", "io_unclosed", "io_unnamed",
    "log_file", "log_inject", "log_limits", "os_pread", "recursion_limit_deep", "set_of_objects_hashes",
    "shadow_quiet", "std_bz2", "std_collections_more", "std_compressed_files", "std_configparser",
    "std_csv_sniffer", "std_difflib", "std_gzip", "std_hashlib", "std_html", "std_htmlparser", "std_json_files",
    "std_lzma", "std_mimetypes", "std_pathlib", "std_re", "std_re_assertions", "std_subprocess",
    "std_tomllib_typed", "std_zlib", "std_zstd", "str_find_periodic", "suspended_at_end",
    "vm_dynamic_compat_containers", "vm_dynamic_compat_limits", "vm_dynamic_function_identity",
    "vm_dynamic_place_caches",
}

# (-Wno-reserved-module-identifier: a module of the program may be named _scan)
RESERVED_FLAGS = "-Wreserved-identifier -Werror=reserved-identifier -Werror=return-type -Werror=tautological-compare -Werror=unused-value -Wno-reserved-module-identifier"


def reserved_env(cc: str, env: dict[str, str] | None) -> dict[str, str] | None:
    if cc.split("=")[0] != "clang":
        return env
    base = env if env is not None else dict(os.environ)
    return {**base, "SNAKEHEAD_CLANG_FLAGS": (base.get("SNAKEHEAD_CLANG_FLAGS", "") + " " + RESERVED_FLAGS).strip()}


def limit_memory() -> None:
    import resource

    resource.setrlimit(resource.RLIMIT_AS, (4 << 30, 4 << 30))


def wrapping(snakehead: Path, toolchains: list[str], part: shard.Shard, bits: str) -> int:
    """Each program with ints of [bits] bits that wrap, every proven range checked where it runs: a wrong proof stops it with
    its own message. What the program prints is not CPython's where its numbers pass them, so it is not looked at."""
    ran = refused = slow = failed = 0
    for program, py_file, snakehead_file, pargs in part.of(PROGRAMS):
        extra_env = program_env(py_file)
        for cc in toolchains:
            out = BUILD / (cc.replace("=", "-").replace("/", "-") + f"-wrapping{bits}" + part.suffix)
            b = run([str(snakehead), "build", str(ROOT / snakehead_file), *compiled_by(cc), "--build-dir", str(out), "-X", "assert-ranges", f"--config=build.int={bits}"])
            if b.returncode != 0:
                # an int literal past 64 bits, a claim only ints of any size can keep, a host that is a module
                known = program in MODULE_HOSTS or "error: " in b.stderr and "generated C++" not in b.stderr
                refused += known
                failed += not known
                if not known:
                    print(f"BUILD FAILED {program} ({cc})\n{b.stdout[-2000:]}{ends(b.stderr)}")
                continue
            try:
                r = subprocess.run([b.stdout.strip().splitlines()[-1], *pargs], capture_output=True, text=True, encoding="utf-8", errors="replace",
                                   env={**os.environ, **extra_env}, stdin=subprocess.DEVNULL, timeout=60,
                                   # (a range that wraps may ask for a list of 2**63 elements: a MemoryError then)
                                   preexec_fn=None if sys.platform == "win32" else limit_memory)
            except subprocess.TimeoutExpired:
                slow += 1      # a loop that ends only where its numbers do not wrap
                continue
            ran += 1
            if "a range the compiler proved does not hold" in r.stderr or r.returncode < 0 and r.returncode != -signal.SIGINT:   # (keyboard_interrupt ends by it)
                failed += 1
                print(f"WRONG {program} ({cc}): exit {r.returncode}\n{r.stderr[-2000:]}")
    print(f"Ints of {bits} bits that wrap (--int {bits}), every proven range checked: {ran} programs run, {refused} refused, {slow} stopped after a minute, {failed} failures")
    return 1 if failed else 0


Program = tuple[str, str, str, list[str]]
TIMES = ROOT / "tests" / "corpus_times.txt"
LONG = 4   # (a program that takes so many times the middling one's is named)


class Ledger:
    """--record and --passed: the builds of this run with their keys, and those that passed before."""
    # the row of a build that passed: each thing the same or known to differ. Any other text is a failure
    PASSED = re.compile(r"\| \S+ \| [^|]+ \| (?:same|known difference \([^|]*\)) \| same \(-?\d+\) \| (?:same|known difference) \([^|]*\) \| "
                        r"(?:same|known difference \([^|]*\)|) \|")

    def __init__(self, passed: Path | None, record: Path | None) -> None:
        self.on = passed is not None or record is not None
        self.passed: dict[str, str] = json.loads(passed.read_text(encoding="utf-8")) if passed else {}
        self.record, self.builds, self.carried = record, list[tuple[str, str, int]](), 0

    def key(self, program: Program, label: str, cmd: list[str], env: dict[str, str] | None) -> str:
        """The key of a build, or "" of one that has none (a program that is not to compile)."""
        import affected
        r = run(cmd, env={**(env or os.environ), "SNAKEHEAD_GENERATED_KEY": "1"})
        lines = r.stdout.splitlines()
        if r.returncode != 0 or not lines or not lines[-1].startswith("generated "):
            return ""
        name, python, source, arguments = program
        files = set(affected.inputs(affected.Program(name, source, python, ("cpp",))))
        # (what a program of a shared directory may read beside it)
        files |= {f for f in (ROOT / affected.home(source)).glob("*") if f.is_file() and f.suffix not in (".py", ".pyi", ".pyc")}
        parts = [label, *program[:3], *arguments, lines[-1], r.stderr.replace(str(ROOT), "<root>")]
        parts += [f"{f.relative_to(ROOT).as_posix()} {hashlib.sha256(f.read_bytes().replace(b'\r\n', b'\n')).hexdigest()}" for f in sorted(files)]
        return hashlib.sha256("\0".join(parts).encode()).hexdigest()[:32]

    def finish(self, rows: list[str]) -> None:
        if self.record:
            results = {what: {key: program for key, program, at in self.builds if (at < len(rows) and self.PASSED.fullmatch(rows[at]) is not None) == (what == "passed")}
                       for what in ("passed", "failed")}
            self.record.write_text(json.dumps(results), encoding="utf-8")


def options_named() -> str:
    """The options that decide how long a program takes: the command's, less those that choose programs."""
    words, skip = [], False
    for w in sys.argv[1:]:
        if skip or w in ("--shard", "--only", "--programs", "--snakehead", "--passed", "--record", "--hash-seed"):
            skip = not skip
        elif not w.startswith(("--shard=", "--only=", "--programs=", "--snakehead=", "--passed=", "--record=", "--hash-seed=")):
            words.append(w)
    return " ".join(words)


def known_times() -> dict[str, float]:
    """The seconds of the long programs under these options, and "*", the middling program's: TIMES' lines
    are "OPTIONS: PROGRAM SECONDS"."""
    found = {}
    for line in TIMES.read_text(encoding="utf-8").splitlines():
        options, _, rest = line.rpartition(": ")
        if options == options_named() and not line.startswith("#"):
            program, seconds = rest.split()
            found[program] = float(seconds)
    return found


def timed(programs: list[Program], took: dict[str, float]) -> Iterator[Program]:
    """[programs], one by one, the seconds between two of them in [took]."""
    for p in programs:
        begun = time.monotonic()
        yield p
        took[p[0]] = time.monotonic() - begun


def print_times(took: dict[str, float]) -> None:
    """The first program's time has the runtime's build in it, and is said to."""
    middling, first = statistics.median(took.values()), next(iter(took))
    print(f"time: {options_named()}: * {middling:.1f}")
    for program, seconds in sorted(took.items(), key=lambda x: -x[1]):
        if program == first or seconds >= max(LONG * middling, 1.0):
            print(f"time: {options_named()}: {program} {seconds:.1f}{' first' if program == first else ''}")


def ends(text: str, most: int = 2000) -> str:
    """The beginning and the end of a long text: a linker that crashes says why first, and then pages of addresses"""
    return text if len(text) <= 2 * most else f"{text[:most]}\n[...]\n{text[-most:]}"


def in_parts(n: int) -> int:
    """This run as [n] parts at once, each a process with a build directory of its own; what each says is printed when it has ended."""
    parts = [subprocess.Popen([sys.executable, __file__, *sys.argv[1:], "--shard", f"{k}/{n}"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True, encoding="utf-8", errors="replace", env={**os.environ, "PYTHONUTF8": "1"}) for k in range(1, n + 1)]
    with ThreadPoolExecutor(n) as pool:   # (all are read at once: none waits for a full pipe)
        for said, _ in pool.map(lambda p: p.communicate(), parts):
            print(said, flush=True)
    failed = [k for k, p in enumerate(parts, 1) if p.returncode != 0]
    print(f"{n} parts at once: " + (f"**differences found** in {', '.join(f'{k}/{n}' for k in failed)}." if failed else "all equal."))
    return 1 if failed else 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", action="append", default=[])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--modules", action="store_true", help="build in the C++20 module form (snakehead build --cxx-modules; the header form is the default)")
    ap.add_argument("--no-modules", action="store_true", help="the header form explicitly (the default)")
    ap.add_argument("--poison-frames", action="store_true",
                    help="build frame objects in storage of ones (SNAKEHEAD_POISON_FRAMES; clang and GCC)")
    ap.add_argument("--poison-freed", action="store_true",
                    help="fill every freed cell with a pattern (SNAKEHEAD_GC_POISON=1; clang and GCC)")
    ap.add_argument("--store-entry", action="store_true",
                    help="build with T7's store entry on (SNAKEHEAD_GC_STORE_ENTRY; clang and GCC)")
    ap.add_argument("--release", action="store_true", help="build in the release profile (snakehead build --release)")
    ap.add_argument("--debug-checks", action="store_true",
                    help="with --release: keep the runtime's debug checks (snakehead build --debug-checks)")
    ap.add_argument("--stress", action="store_true",
                    help="collect at every safe point of the shadow stack (SNAKEHEAD_GC_STRESS, SNAKEHEAD_SHADOW_STACK=check; clang and GCC)")
    ap.add_argument("--stress-steps", action="store_true",
                    help="with --stress: a step of a mark at each safe point, and each mark checked by a whole one (SNAKEHEAD_GC_STRESS_STEPS): what the write barrier leaves out is found")
    ap.add_argument("--sanitize", choices=["thread", "address"],
                    help="build with ThreadSanitizer or AddressSanitizer (clang and GCC); a report fails the program")
    ap.add_argument("--threads", action="store_true", help="only the programs that import threading")
    ap.add_argument("--all-threads", action="store_true",
                    help="build every program as one that imports threading (--threads=always): its module variables' objects are shared, "
                         "so each store into one that does not publish what it stores is found (with --stress at once, in a cycle of the shared heap)")
    ap.add_argument("--one-thread", action="store_true",
                    help="with --all-threads: as such a program runs before its first start(), when no operation takes a lock (otherwise as after it)")
    ap.add_argument("--share-at-call", action="store_true",
                    help="with --all-threads: the data is shared in the middle, at a construction or a call of a function value that differs "
                         "from program to program (SNAKEHEAD_SHARE_AT sets which), as a first start() there does")
    ap.add_argument("--racy", action="store_true",
                    help="build with --threads=racy (SPEC.md 5.3 T2): only the programs that synchronise all they share, which say so in their text; with --all-threads, those of one thread as well")
    ap.add_argument("--gc-freeze", action="store_true", help="with --gc-mini: what is live is frozen again and again, and each mark "
                    "checked by a whole one (docs/design/freeze.md)")
    ap.add_argument("--gc-steps", action="store_true", help="with --gc-mini: its marks and sweeps by steps, each mark checked by a whole one "
                    "(docs/design/mini-steps.md)")
    ap.add_argument("--gc-generational", action="store_true", help="build with the generational collector (gc = \"generational\"), which moves what lives of the young every "
                    "2 KiB or so, each mark checked by a whole one (docs/memory.md, \"Generations\")")
    ap.add_argument("--gc-mini", type=int, nargs="?", const=MINI_ARENA, metavar="BYTES",
                    help="build with the mini collector (--gc mini) in an arena of BYTES (default "
                         f"{MINI_ARENA}), so that it collects often; clang and GCC")
    ap.add_argument("--gc-mini-large", type=int, metavar="BYTES",
                    help="with --gc-mini: a large-object arena of BYTES as well (SNAKEHEAD_GC_MINI_LARGE_ARENA)")
    ap.add_argument("--gc-mini-grow", action="store_true",
                    help="with --gc-mini: the arenas grow from malloc when full (not SNAKEHEAD_GC_MINI_NO_GROW)")
    ap.add_argument("--no-bigint", action="store_true",
                    help="build with int as 64 bits that wrap (snakehead build --int=native): for programs whose ints stay small, as with --threads")
    ap.add_argument("--int", choices=["64", "32"], help="build with int as so many bits that wrap (snakehead build --int N); the "
                    "programs of tests/intN_not_run.txt are not run")
    ap.add_argument("--assert-ranges", action="store_true",
                    help="check every range the compiler proved where it runs (snakehead build -X assert-ranges): the range rules' soundness test")
    ap.add_argument("--no-opt", action="store_true",
                    help="build the programs as written, without the rewrites of the HIR (SNAKEHEAD_NO_OPT=1)")
    ap.add_argument("--assert-wrapping", action="store_true",
                    help="every program with ints of 64 bits that wrap (--int 32: of 32) and its ranges checked (--int 64 -X assert-ranges); no output is compared, "
                         "only that every proven range holds and no program crashes")
    ap.add_argument("--require-lld", action="store_true",
                    help="fail a build that links without lld (no link-time optimisation with clang)")
    ap.add_argument("--hash-seed", default="0", metavar="N",
                    help="the seed of the hashes of strs and bytes, CPython's and the program's (PYTHONHASHSEED, SNAKEHEAD_HASH_SEED; "
                         "default 0, which a WebAssembly build has whatever is said)")
    shard.add_option(ap)
    ap.add_argument("-j", type=int, default=os.cpu_count() or 1, metavar="N",
                    help="without --shard: run the programs in N parts at once (default: the processors)")
    ap.add_argument("--only", metavar="TEXT", help="only the programs whose name holds TEXT")
    ap.add_argument("--programs", type=Path, metavar="FILE", help="only the programs FILE names, one a line (tests/affected.py)")
    ap.add_argument("--passed", type=Path, metavar="FILE", help="the keys of builds that passed before (JSON: key to where), which are not built again")
    ap.add_argument("--record", type=Path, metavar="FILE", help="write the keys of the builds that passed and failed to FILE")
    args = ap.parse_args()
    if args.stress_steps and not args.stress:
        ap.error("--stress-steps goes with --stress")
    if args.stress:
        global LIMIT
        LIMIT = 1200
    PY_ENV["PYTHONHASHSEED"] = os.environ["SNAKEHEAD_HASH_SEED"] = args.hash_seed
    programs = [p for p in PROGRAMS if args.only is None or args.only in p[0]]
    if args.programs:
        names = set(shard.named(args.programs))
        if unknown := names - {p[0] for p in PROGRAMS}:
            ap.error(f"--programs: no program is named {', '.join(sorted(unknown))}")
        programs = [p for p in programs if p[0] in names]
    if args.threads:
        programs = [p for p in programs if threaded(p)]
    if args.racy:   # (with --all-threads, the programs of one thread as well, which races with nobody)
        programs = [p for p in programs if (uses_threads(p[1]) and (ROOT / p[1]).is_file() and RACY_MARK in (ROOT / p[1]).read_text(encoding="utf-8"))
                    or (args.all_threads and not threaded(p))]
    require_oracle("tests/corpus_test.py")
    if args.shard.n == 1 and not (args.passed or args.record) and min(args.j, len(programs)) > 1:
        return in_parts(min(args.j, len(programs)))
    toolchains = args.cc or default_toolchains()
    if args.no_opt:
        os.environ["SNAKEHEAD_NO_OPT"] = "1"
    if args.assert_wrapping:
        return wrapping(args.snakehead, toolchains, args.shard, args.int or "64")
    form = ((["--config=build.cxx-modules=true"] if args.modules else []) + (["--release"] if args.release else []) + (["--config=profile.release.debug-checks=true"] if args.debug_checks else []) + (["-X", "assert-ranges"] if args.assert_ranges else [])
            + (['--config=build.int="native"'] if args.no_bigint else []) + ([f"--config=build.int={args.int}"] if args.int else []) + (['--config=build.threads="racy"'] if args.racy else []) + (["-X", "threads-always"] if args.all_threads else []))
    build_env = None
    defines = ((["-DSNAKEHEAD_POISON_FRAMES"] if args.poison_frames else []) + (["-DSNAKEHEAD_GC_STORE_ENTRY"] if args.store_entry else [])
               + (["-DSNAKEHEAD_GC_STRESS", "-ftrivial-auto-var-init=pattern"] if args.stress else [])
               + (["-DSNAKEHEAD_GC_STRESS_STEPS"] if args.stress_steps else [])
               + (["-DSNAKEHEAD_SHARE_AT_CALL"] if args.share_at_call else ["-DSNAKEHEAD_THREADS_MET"] if args.all_threads and not args.one_thread else [])
               + (["-DSNAKEHEAD_GC_POISON=1"] if args.poison_freed or args.stress else [])
               + ([f"-fsanitize={args.sanitize}"] if args.sanitize else []))
    if args.stress:
        # the shadow stack's frames and safe points in the generated code, each safe point a
        # whole collection, freed cells poisoned
        os.environ["SNAKEHEAD_SHADOW_STACK"] = os.environ.get("SNAKEHEAD_SHADOW_STACK", "check")
        os.environ["SNAKEHEAD_NO_CACHE"] = "1"
    if defines:
        if any(cc.split("=")[0] not in ("clang", "gcc", "wasm") for cc in toolchains):
            ap.error("--poison-frames, --poison-freed, --store-entry, --stress and --sanitize take clang, GCC and Emscripten toolchains only (SNAKEHEAD_CLANG_FLAGS)")
        build_env = {**os.environ, "SNAKEHEAD_CLANG_FLAGS": " ".join([os.environ.get("SNAKEHEAD_CLANG_FLAGS", ""), *defines]).strip()}
    if args.gc_generational:
        base = build_env if build_env is not None else dict(os.environ)
        build_env = {**base, "SNAKEHEAD_CLANG_FLAGS": (base.get("SNAKEHEAD_CLANG_FLAGS", "") + " -DSNAKEHEAD_GC_GENERATIONAL").strip()}
        os.environ.update({"SNAKEHEAD_GC_NURSERY": "0.002", "SNAKEHEAD_GC_OLD_FROM": "0", "SNAKEHEAD_GC_VERIFY": "1"})
    if args.gc_mini is not None:
        if any(cc.split("=")[0] not in ("clang", "gcc") for cc in toolchains):
            ap.error("--gc-mini takes clang and GCC toolchains only (SNAKEHEAD_CLANG_FLAGS)")
        base = build_env if build_env is not None else dict(os.environ)
        build_env = {**base, "SNAKEHEAD_CLANG_FLAGS": (base.get("SNAKEHEAD_CLANG_FLAGS", "")
                     + f" -DSNAKEHEAD_GC_MINI -DSNAKEHEAD_GC_MINI_ARENA={args.gc_mini}u"
                     + (f" -DSNAKEHEAD_GC_MINI_LARGE_ARENA={args.gc_mini_large}u" if args.gc_mini_large else "")
                     + (" -DSNAKEHEAD_GC_MINI_STEPS" if args.gc_steps else "")
                     + (" -DSNAKEHEAD_GC_FREEZE" if args.gc_freeze else "")
                     + ("" if args.gc_mini_grow else " -DSNAKEHEAD_GC_MINI_NO_GROW")).strip()}
    rows = ["| program | toolchain | stdout | exit status | exception | report |", "|---|---|---|---|---|---|"]
    ok = True
    seconds = known_times()
    programs = args.shard.of(programs, (lambda p: seconds.get(p[0], seconds["*"])) if seconds else None)
    # stubgen reads C++ with clang: checked when a clang toolchain is tested
    clang_tested = any(cc == "clang" or cc.startswith("clang=") for cc in toolchains)
    for project in sorted((ROOT / "tests" / "hosts").glob("*/snakehead.toml")) if clang_tested and args.shard.k == 1 else []:
        if args.programs and not any((ROOT / p[2]).is_relative_to(project.parent) for p in programs):
            continue   # (--programs: the projects of the programs it names)
        r = run([str(args.snakehead), "stubgen", "--check", "--manifest-path", str(project)])
        if r.returncode != 0:
            ok = False
            print(f"stale stubs in {project.parent}:\n{r.stdout}{r.stderr}")
    size = args.int or ("64" if args.no_bigint else None)
    size_not_run = {} if size is None else dict(line.split(": ", 1) for line in (ROOT / "tests" / f"int{size}_not_run.txt").read_text(encoding="utf-8").splitlines()
                                                if line and not line.startswith("#"))
    took: dict[str, float] = {}
    ledger = Ledger(args.passed, args.record)
    for program, py_file, snakehead_file, pargs in timed(programs, took):
        if args.gc_mini is not None and program in MINI_NOT_RUN:
            rows.append(f"| {program} | | not run with the mini collector: {MINI_NOT_RUN[program]} | | | |")
            continue
        if (uses_threads(py_file) or uses_threads(snakehead_file)) and (args.gc_mini is not None or args.store_entry or toolchains == ["wasm"]):
            rows.append(f"| {program} | | not run: it imports threading (SPEC.md 5.3: no WebAssembly, no mini collector; T7's store entry is always on) | | | |")
            continue
        if program in size_not_run:
            rows.append(f"| {program} | | not run with an int of {size} bits: {size_not_run[program]} | | | |")
            continue
        if args.all_threads and program in ALL_THREADS_NOT_RUN:
            rows.append(f"| {program} | | not run under --all-threads: {ALL_THREADS_NOT_RUN[program]} | | | |")
            continue
        if program in NEEDS_OPENSSL and toolchains == ["wasm"]:
            rows.append(f"| {program} | | not run: it imports ssl, and there is no OpenSSL for WebAssembly | | | |")
            continue
        if program in CHILDREN and (sys.platform == "win32" or toolchains == ["wasm"]):
            rows.append(f"| {program} | | not run: it imports subprocess, which Windows and WebAssembly do not have yet | | | |")
            continue
        if toolchains == ["wasm"] and program in WASM_NOT_RUN:
            rows.append(f"| {program} | | not run on WebAssembly: {WASM_NOT_RUN[program]} | | | |")
            continue
        if sys.platform == "win32" and program in WINDOWS_NOT_RUN:
            rows.append(f"| {program} | | not run on Windows: {WINDOWS_NOT_RUN[program]} | | | |")
            continue
        if args.stress_steps and program in STEPS_NOT_RUN:
            rows.append(f"| {program} | | not run under --stress-steps: {STEPS_NOT_RUN[program]} | | | |")
            continue
        if args.stress and program in STRESS_NOT_RUN:
            rows.append(f"| {program} | | not run under --stress: {STRESS_NOT_RUN[program]} | | | |")
            continue
        needs = needs_python(py_file)
        if needs is not None and sys.version_info < needs:
            # a program of a newer CPython's API (heapq's max-heap functions, 3.14): the oracle's
            # older CPython cannot run it
            rows.append(f"| {program} | | skipped: CPython {needs[0]}.{needs[1]} | | | |")
            continue
        py_cmd, py_cwd, program_dir = python_command(py_file)
        if program in ONE_TURN:
            py_cmd = [py_cmd[0], "-c", ONE_TURN_RUN, *py_cmd[1:]]
        py_env = {**PY_ENV, "PYTHONPATH": os.pathsep.join([PY_ENV["PYTHONPATH"], *(str(ROOT / d) for d in SEARCH_PATHS.get(program, []))])}
        extra_env = program_env(py_file)
        py_env.update(extra_env)
        if args.share_at_call and "SNAKEHEAD_SHARE_AT" not in os.environ:
            extra_env = {**extra_env, "SNAKEHEAD_SHARE_AT": str(sum(program.encode()) % 40 + 1)}
        run_env = {**os.environ, **extra_env} if extra_env else None
        py = run([*py_cmd, *pargs], env=py_env, cwd=py_cwd)
        # the report programs (tests/reports) also in the release profile: an optimiser inlines
        # the frames a jump leaves into each other (report.cpp, resolve)
        profiles = [args.release, True] if program in REPORT_PROGRAMS and not args.release else [args.release]
        for cc, release in [(cc, release) for cc in toolchains for release in profiles]:
            label = cc if "=" not in cc else (
                "gcc " + Path(cc.split("=", 1)[1]).name if cc.startswith("gcc=") else "clang " + Path(cc.split("=", 1)[1]).parts[-4])
            if release and not args.release:
                label += " release"
            checks = release and program in DEBUG_CHECK_PROGRAMS and not args.debug_checks
            headers = not args.modules or cc.split("=")[0] == "gcc"
            grows = args.gc_mini is not None and (args.gc_mini_grow or program in MINI_GROW)
            out = BUILD / (label.replace(" ", "-") + ("-headers" if headers else "") + ("-poison" if args.poison_frames else "") + ("-freed" if args.poison_freed else "")
                         + ("-store" if args.store_entry else "") + ("-steps" if args.stress_steps else "-stress" if args.stress else "") + (f"-{args.sanitize}" if args.sanitize else "")
                         + (f"-mini{args.gc_mini}" if args.gc_mini is not None else "")
                         + (f"-large{args.gc_mini_large}" if args.gc_mini is not None and args.gc_mini_large else "")
                         + ("-steps" if args.gc_steps else "")
                         + ("-generational" if args.gc_generational else "")
                         + ("-freeze" if args.gc_freeze else "")
                         + ("-grow" if grows else "")
                         + ("-checks" if checks or args.debug_checks else "")
                         + ("-asserted" if args.assert_ranges else "") + ("-wrap" if args.no_bigint else "") + (f"-int{args.int}" if args.int else "") + ("-racy" if args.racy else "") + ("-allthreads" if args.all_threads else "") + ("-no-opt" if args.no_opt else "") + ("-one" if args.one_thread else "") + ("-atcall" if args.share_at_call else "") + args.shard.suffix)
            cmd = [str(args.snakehead), "build", str(ROOT / snakehead_file), *compiled_by(cc), "--build-dir", str(out), *form,
                   *(["--release"] if release and not args.release else []), *(["--config=profile.release.debug-checks=true"] if checks else [])]
            cc_env = reserved_env(cc, build_env)
            if grows and cc_env is not None:
                cc_env = {**cc_env, "SNAKEHEAD_CLANG_FLAGS": cc_env["SNAKEHEAD_CLANG_FLAGS"].replace("-DSNAKEHEAD_GC_MINI_NO_GROW", "")}
            if ledger.on and (key := ledger.key((program, py_file, snakehead_file, pargs), label, cmd, cc_env)):
                if key in ledger.passed:
                    ledger.carried += 1
                    rows.append(f"| {program} | {label} | passed before ({ledger.passed[key]}) | | | |")
                    continue
                ledger.builds.append((key, program, len(rows)))
            b = run(cmd, env=cc_env)
            if headers and program in MODULE_HOSTS:
                rejected = b.returncode != 0 and MODULE_HOST_ERROR in b.stderr
                ok = ok and rejected
                rows.append(f"| {program} | {label} | {'module host, rejected' if rejected else 'NOT REJECTED'} | | | |")
                if not rejected:
                    sys.stderr.write(b.stdout + b.stderr)
                continue
            if not headers and program in RUNTIME_HEADER_HOSTS and b.returncode == 0 \
                    and (RUNTIME_HEADER_HOST_NOTE in b.stderr) != (noted := program in RUNTIME_HEADER_RUNNERS or clang_major(cc) not in (19, 20)):
                ok = False
                rows.append(f"| {program} | {label} | {'BUILT WITHOUT' if noted else 'BUILT WITH'} THE HEADER-FORM NOTE | | |")
                continue
            if b.returncode != 0 and cc == "msvc" and not headers and program in MSVC_MODULES_NOT_BUILT:
                rows.append(f"| {program} | {label} | known not to build: {MSVC_MODULES_NOT_BUILT[program]} | | | |")
                continue
            if b.returncode != 0:
                ok = False
                rows.append(f"| {program} | {label} | BUILD FAILED | | |")
                sys.stderr.write(b.stdout + b.stderr)
                continue
            exe = b.stdout.strip().splitlines()[-1]
            if args.require_lld and not linked_with_lto(exe):
                ok = False
                rows.append(f"| {program} | {label} | LINKED WITHOUT LLD (no link-time optimisation) | | |")
                sys.stderr.write(b.stderr)
                continue
            if exe.endswith(".js"):   # WebAssembly: node runs it
                r = run_program([os.environ.get("EMSDK_NODE") or "node", exe, *pargs], env=run_env)
                if "wasm offset" in r.stderr:
                    # a fault the runtime could not resolve itself (no llvm-symbolizer): `snakehead
                    # run` turns its wasm offset into the Python line
                    r = run([*cmd[:1], "run", *cmd[2:], "--", *pargs], env={**(cc_env or os.environ), **extra_env})
                if program in KNOWN_WASM_STDERR:
                    r.stderr = r.stderr.replace(*KNOWN_WASM_STDERR[program])
            else:
                r = run_program([exe, *pargs], env=run_env)
            # the report: only where both run the same file
            compared = py_file == snakehead_file and (has_report(py.stderr) or has_report(r.stderr))
            py_report = normalize(py.stderr, program_dir, cpython=True) if compared else ""
            report = normalize(r.stderr, program_dir, cpython=False) if compared else ""
            py_line = fault_line(py.stderr, program_dir) if compared else None
            line = fault_line(r.stderr, program_dir) if py_line is not None else None
            known = (sys.platform == "win32" and cc.split("=")[0] in ("msvc", "clang")
                     and py_line is not None and line is not None
                     and statement_line_known(program, py_file, line, py_line, report))
            if known:   # CodeView's line for the innermost frame: CPython's otherwise
                report = report.replace(f"line {line[1]},", f"line {py_line[1]},")
                report = replace_innermost_source(report, py_report)
            message_known = (program in KNOWN_MESSAGES and report != py_report
                             and without_message(report, exception_type(py.stderr))
                             == without_message(py_report, exception_type(py.stderr)))
            # a documented stdout difference (SPEC.md 8.1 item 1): both sides are pinned
            known_stdout = KNOWN_STDOUT.get(program)
            stdout_known = known_stdout is not None and (r.stdout, py.stdout) == known_stdout
            if args.gc_mini is not None and program in KNOWN_MINI_STDOUT:
                stdout_known = (r.stdout, py.stdout) == KNOWN_MINI_STDOUT[program]
            stdout_known = stdout_known or statement_output_known(program, r.stdout, py.stdout) or fused_output_known(program, r.stdout, py.stdout)
            # on WebAssembly, the depth of RecursionError (SPEC.md 8.1 item 3)
            wasm_known = exe.endswith(".js") and known_wasm_stdout(program, r.stdout, py.stdout)
            stdout_known = stdout_known or wasm_known
            # with the mini collector, a program that needs a larger arena than the one given
            if (args.gc_mini is not None and "gc-mini: " in r.stderr and " bytes asked for" in r.stderr
                    and not args.gc_mini_grow
                    and MINI_ARENA_NEEDS.get(program, 0) > args.gc_mini + (args.gc_mini_large or 0)):
                rows.append(f"| {program} | {label} | arena too small: needs {MINI_ARENA_NEEDS[program] >> 10} KiB | | | |")
                continue
            # on WebAssembly, a recursion past its limit (KNOWN_WASM_DEPTH)
            depth_known = (exe.endswith(".js") and program in KNOWN_WASM_DEPTH
                           and exception_type(r.stderr) == "RecursionError")
            same = (r.stdout == py.stdout or stdout_known, r.returncode == py.returncode,
                    exception_type(r.stderr) == exception_type(py.stderr) or depth_known,
                    report == py_report or message_known or depth_known)
            if args.sanitize and "Sanitizer" in r.stderr:
                ok = False
                sys.stderr.write(f"--- {program} ({label}): the sanitizer's report\n{r.stderr}\n")
                rows.append(f"| {program} | {label} | SANITIZER REPORT | | | |")
                continue
            ok = ok and all(same)
            if all(same) and shutil.disk_usage(BUILD).free < DISK_KEPT:   # (all of them take tens of gigabytes: a full disk would fail every later program)
                Path(exe).unlink(missing_ok=True)
            exc = exception_type(py.stderr) or "none"
            stdout_text = ("same" if r.stdout == py.stdout
                           else "known difference (SPEC.md 8.1 item 3)" if wasm_known
                           else "known difference (SPEC.md 8.1 item 1)" if stdout_known
                           else f"DIFFERENT ({first_difference(r.stdout, py.stdout)[:300].replace('|', '/')})")
            report_text = "" if not compared or not py_report else (
                "known difference (SPEC.md 8.1 item 3: RecursionError at 200)" if depth_known
                else "known difference (CodeView)" if known and same[3]
                else f"known difference ({KNOWN_MESSAGES[program]})" if message_known
                else "same" if same[3] else f"DIFFERENT ({first_difference(report, py_report)})")
            if compared and not same[3] and not depth_known:
                sys.stderr.write(f"--- {program} ({label}): the report\n{report}\n--- CPython's\n{py_report}\n")
            rows.append(f"| {program} | {label} | {stdout_text} | "
                        f"{'same' if same[1] else 'DIFFERENT'} ({r.returncode}) | "
                        f"{'known difference' if depth_known else 'same' if same[2] else 'DIFFERENT'} ({exc}) | {report_text} |")
    ledger.finish(rows)
    if args.modules:
        rows.insert(0, "Built with C++20 modules (--cxx-modules).\n")
    if args.release:
        rows.insert(0, "Built in the release profile (--release" + (" --debug-checks" if args.debug_checks else "") + ").\n")
    if args.poison_frames:
        rows.insert(0, "Frame objects built in storage of ones (--poison-frames).\n")
    if args.store_entry:
        rows.insert(0, "Built with T7's store entry on (--store-entry).\n")
    if args.gc_mini is not None:
        rows.insert(0, f"Built with the mini collector in an arena of {args.gc_mini} bytes (--gc-mini)"
                    + (f", a large-object arena of {args.gc_mini_large}" if args.gc_mini_large else "")
                    + (", growing" if args.gc_mini_grow else "") + ".\n")
    if args.sanitize:
        rows.insert(0, f"Built with -fsanitize={args.sanitize} (--sanitize).\n")
    if args.poison_freed:
        rows.insert(0, "Freed cells filled with a pattern (--poison-freed).\n")
    if args.no_opt:
        rows.insert(0, "Built without the rewrites of the HIR (-X no-opt).\n")
    if args.assert_ranges:
        rows.insert(0, "Every proven range checked where it runs (-X assert-ranges).\n")
    if args.shard.n > 1:
        rows.insert(0, f"Part {args.shard.k} of {args.shard.n}: {len(programs)} of {len(PROGRAMS)} programs (--shard).\n")
    print("\n".join(rows))
    if ledger.carried:
        print(f"\n{ledger.carried} builds passed before with the same key.")
    else:
        print_times(took)
    print("\nAll equal." if ok else "\n**Differences found.**")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
